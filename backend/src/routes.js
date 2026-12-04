const express = require('express');
const mongoose = require('mongoose');
const rateLimit = require('express-rate-limit');
const { createHash, timingSafeEqual } = require('node:crypto');
const bcrypt = require('bcryptjs');
const jwt = require('jsonwebtoken');
const { z } = require('zod');
const { auth } = require('./middleware/auth');
const { analysisSchema, GeminiProviderError } = require('./services/gemini_analyzer');
const { createNotification, pickupNotification } = require('./services/notifications');
const { makeMarketRateRouter } = require('./market_rates');

const registerSchema = z.object({ name: z.string().trim().min(2).max(100), email: z.string().trim().email().max(254), password: z.string().min(8).max(72) }).strict();
const loginSchema = z.object({ email: z.string().trim().email(), password: z.string().min(1).max(72) }).strict();
const partnerRegisterSchema = z.object({
  name: z.string().trim().min(2).max(100), email: z.string().trim().email().max(254),
  phone: z.string().trim().min(7).max(30), password: z.string().min(8).max(72),
  address: z.string().trim().min(5).max(500), city: z.string().trim().min(2).max(100),
  pinCode: z.string().trim().regex(/^[A-Za-z0-9 -]{3,12}$/), serviceArea: z.string().trim().min(2).max(200),
  businessName: z.string().trim().max(120).optional(),
  partnerType: z.enum(['', 'Collector', 'Recycler', 'Refurbisher', 'Reuse Center']).optional(),
  acceptedCategories: z.array(z.enum(['Electronics', 'Computers', 'Mobile phones', 'Batteries', 'Appliances', 'Cables'])).max(6).optional(),
}).strict();
const partnerProfileSchema = partnerRegisterSchema.omit({ email: true, password: true }).extend({ partnerAvailable: z.boolean() }).strict();
const partnerApprovalSchema = z.object({ status: z.enum(['approved', 'rejected', 'suspended', 'pending']), reason: z.string().trim().max(500).optional() }).strict();
const partnerRejectSchema = z.object({ reason: z.string().trim().max(500).optional() }).strict();
const cancellationSchema = z.object({ reason: z.string().trim().max(300).optional() }).strict();
const createSchema = z.object({
  item: z.object({ category: z.string().trim().min(2).max(60), name: z.string().trim().min(2).max(120), condition: z.string().trim().min(2).max(60), brandModel: z.string().max(120).optional(), quantity: z.number().int().min(1).max(999).default(1), imageReference: z.string().max(500).optional() }).strict(),
  pickup: z.object({ address: z.string().trim().min(5).max(500), contactName: z.string().trim().min(2).max(100), contactPhone: z.string().trim().min(5).max(30), preferredDate: z.string().max(40).optional(), preferredTime: z.string().max(60).optional(), notes: z.string().max(500).optional(), preferredPartnerId: z.string().optional() }).strict(),
}).strict();
const statusSchema = z.object({ status: z.enum(['Collected', 'ReceivedForProcessing', 'Completed']), note: z.string().trim().max(500).optional() }).strict();
const historyQuerySchema = z.object({
  page: z.coerce.number().int().min(1).max(1000000).default(1),
  limit: z.coerce.number().int().min(1).max(50).default(20),
}).strict();
const adminListQuerySchema = z.object({
  page: z.coerce.number().int().min(1).max(1000000).default(1),
  limit: z.coerce.number().int().min(1).max(50).default(20),
  search: z.string().trim().max(100).optional(),
  status: z.enum(['Submitted', 'Accepted', 'Collected', 'ReceivedForProcessing', 'Completed', 'Cancelled']).optional(),
}).strict();
const imageMimeTypes = new Set(['image/jpeg', 'image/png', 'image/webp']);
const categoryNames = ['plastic', 'paper', 'cardboard', 'glass', 'metal', 'electronics', 'textiles', 'mixedMaterials', 'unknown'];

function imageFormat(image) {
  if (image.length >= 3 && image[0] === 0xff && image[1] === 0xd8 && image[2] === 0xff) return 'image/jpeg';
  if (image.length >= 8 && image.subarray(0, 8).equals(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]))) return 'image/png';
  if (image.length >= 12 && image.toString('ascii', 0, 4) === 'RIFF' && image.toString('ascii', 8, 12) === 'WEBP') return 'image/webp';
  return null;
}

function validate(schema, value) {
  const parsed = schema.safeParse(value);
  if (!parsed.success) {
    const error = new Error('Invalid request data');
    error.status = 400;
    error.details = parsed.error.issues.map((issue) => ({ field: issue.path.join('.'), message: issue.message }));
    throw error;
  }
  return parsed.data;
}

function tokenFor(user, config) {
  return jwt.sign({ sub: user.id, role: user.role }, config.jwtSecret, { expiresIn: config.jwtExpiresIn });
}

function validRequestId(req, res) {
  if (mongoose.isValidObjectId(req.params.id)) return true;
  res.status(400).json({ success: false, error: { message: 'Invalid request ID' } });
  return false;
}

function escapeRegExp(value) {
  const special = new Set(['\\', '^', '$', '.', '*', '+', '?', '(', ')', '[', ']', '{', '}', '|']);
  return [...value].map((character) => special.has(character) ? String.fromCharCode(92) + character : character).join('');
}

module.exports = (models = {}, config = {}, { analyzeImage } = {}) => {
  const router = express.Router();
  router.use((req, _res, next) => { req.models = models; next(); });
  const notifyEligiblePartners = async (pickup, { type, title, message, event }) => {
    try {
      const excludedIds = (pickup.rejectedBy || []).map((id) => id.toString());
      const partners = await models.User.find({
        role: 'partner', active: true, partnerStatus: 'approved', partnerAvailable: true,
        _id: { $nin: excludedIds },
      }).select('_id').limit(100).lean();
      await Promise.all(partners.map((partner) => createNotification(models, pickupNotification({
        userId: partner._id,
        pickupId: pickup._id,
        type,
        title,
        message,
        eventKey: `${pickup._id}:${event}:${partner._id}`,
      }))));
    } catch (error) {
      console.error(JSON.stringify({ event: 'notification_recipient_lookup_failure', errorCategory: error.name || 'database_error' }));
    }
  };

  router.post('/admin/provision', async (req, res, next) => {
    const provisioning = config.adminProvisioningEnabled === true
      && Buffer.byteLength(config.adminProvisioningSecret || '', 'utf8') >= 32
      && Boolean(config.adminProvisioningEmail && config.adminProvisioningName && config.adminProvisioningPassword);
    if (!provisioning) return res.status(404).json({ success: false, error: { message: 'Provisioning is unavailable' } });

    const suppliedSecret = req.get('x-admin-provisioning-secret') || '';
    const expectedDigest = createHash('sha256').update(config.adminProvisioningSecret, 'utf8').digest();
    const suppliedDigest = createHash('sha256').update(suppliedSecret, 'utf8').digest();
    if (!timingSafeEqual(expectedDigest, suppliedDigest)) {
      return res.status(403).json({ success: false, error: { message: 'Provisioning request is not authorized' } });
    }

    try {
      const email = config.adminProvisioningEmail.trim().toLowerCase();
      const name = config.adminProvisioningName.trim();
      const password = config.adminProvisioningPassword;
      if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || email.length > 254 || name.length < 2 || name.length > 100
        || password.length < 12 || Buffer.byteLength(password, 'utf8') > 72) {
        return res.status(503).json({ success: false, error: { message: 'Provisioning configuration is invalid' } });
      }
      if (await models.User.exists({ role: 'admin' })) {
        return res.status(409).json({ success: false, error: { message: 'An admin already exists' } });
      }
      if (await models.User.exists({ email })) {
        return res.status(409).json({ success: false, error: { message: 'The configured email is already in use' } });
      }
      await models.User.create({ name, email, passwordHash: await bcrypt.hash(password, 12), role: 'admin' });
      return res.status(201).json({ success: true, data: { message: 'Admin account created' } });
    } catch (error) {
      if (error.code === 11000) {
        return res.status(409).json({ success: false, error: { message: 'An admin already exists or the configured email is already in use' } });
      }
      return next(error);
    }
  });

  router.post('/analysis', auth(config, 'customer'), rateLimit({
    windowMs: 15 * 60 * 1000,
    limit: 10,
    standardHeaders: 'draft-7',
    legacyHeaders: false,
    keyGenerator: (req) => req.user.id,
    handler: (req, res) => {
      console.error(JSON.stringify({ event: 'analysis_failure', requestId: req.requestId || 'unknown', stage: 'rate_limit', httpStatus: 429, errorCategory: 'analysis_rate_limit' }));
      res.status(429).json({ success: false, error: { code: 'ANALYSIS_RATE_LIMIT', message: 'Too many image analyses. Please wait and retry.' }, requestId: req.requestId });
    },
  }), express.raw({ type: 'image/*', limit: '8mb' }), async (req, res, next) => {
    let stage = 'image_validation';
    try {
      if (!Buffer.isBuffer(req.body) || req.body.length === 0) {
        const error = new Error('Choose a JPG, PNG, or WebP image to analyze.'); error.status = 400; error.code = 'INVALID_IMAGE'; throw error;
      }
      const declaredMime = (req.get('content-type') || '').split(';')[0].trim().toLowerCase();
      if (!imageMimeTypes.has(declaredMime) || imageFormat(req.body) !== declaredMime) {
        const error = new Error('The image content does not match a supported JPG, PNG, or WebP format.'); error.status = 400; error.code = 'INVALID_IMAGE'; throw error;
      }
      const manualCategory = req.get('x-recircle-category') || undefined;
      if (manualCategory && !categoryNames.includes(manualCategory)) {
        const error = new Error('Choose a valid item category.'); error.status = 400; throw error;
      }
      if (typeof analyzeImage !== 'function') {
        const error = new GeminiProviderError('Image analysis is not configured on the server.', 503, 'configuration');
        error.stage = 'configuration';
        throw error;
      }
      stage = 'gemini_request';
      const providerResult = await analyzeImage({ image: req.body, mimeType: declaredMime, manualCategory });
      stage = 'response_validation';
      const parsedResult = analysisSchema.safeParse(providerResult);
      if (!parsedResult.success) throw new GeminiProviderError('The image analysis provider returned an unreadable result.', 502, 'response_parse');
      const result = {
        ...parsedResult.data,
        ...(manualCategory ? { category: manualCategory } : {}),
      };
      stage = 'persistence';
      let record;
      try {
        record = await models.AnalysisRecord.create({ user: req.user.id, result });
      } catch (_error) {
        const error = new Error('Analysis could not be saved. Please retry.');
        error.status = 503;
        error.code = 'ANALYSIS_STORAGE_UNAVAILABLE';
        error.stage = 'persistence';
        throw error;
      }
      res.status(201).json({ success: true, data: { ...result, analysisId: record.id, analyzedAt: record.createdAt } });
    } catch (error) {
      error.stage ||= stage;
      console.error(JSON.stringify({ event: 'analysis_failure', requestId: req.requestId || 'unknown', stage: error.stage, httpStatus: error.status || 500, providerStatus: error.providerStatus, attempts: error.attempts, errorCategory: error.category || error.code || 'internal_error' }));
      next(error);
    }
  });

  router.get('/analysis/history', auth(config, 'customer'), async (req, res, next) => {
    try {
      const query = validate(historyQuerySchema, req.query);
      const filter = { user: req.user.id };
      const [records, total] = await Promise.all([
        models.AnalysisRecord.find(filter)
          .sort({ createdAt: -1, _id: -1 })
          .skip((query.page - 1) * query.limit)
          .limit(query.limit)
          .lean(),
        models.AnalysisRecord.countDocuments(filter),
      ]);
      res.json({
        success: true,
        data: {
          items: records.map((record) => ({ id: record._id.toString(), ...record.result, analyzedAt: record.createdAt })),
          pagination: { page: query.page, limit: query.limit, total, totalPages: Math.ceil(total / query.limit) },
        },
      });
    } catch (error) { next(error); }
  });

  router.get('/analysis/history/:id', auth(config, 'customer'), async (req, res, next) => {
    try {
      if (!mongoose.isValidObjectId(req.params.id)) {
        return res.status(400).json({ success: false, error: { message: 'Invalid analysis ID' } });
      }
      const record = await models.AnalysisRecord.findOne({ _id: req.params.id, user: req.user.id }).lean();
      if (!record) return res.status(404).json({ success: false, error: { message: 'Analysis not found' } });
      res.json({ success: true, data: { id: record._id.toString(), ...record.result, analyzedAt: record.createdAt } });
    } catch (error) { next(error); }
  });

  router.post('/auth/register', async (req, res, next) => {
    try {
      const body = validate(registerSchema, req.body);
      const user = await models.User.create({ ...body, email: body.email.toLowerCase(), passwordHash: await bcrypt.hash(body.password, 12), role: 'customer' });
      res.status(201).json({ success: true, data: { token: tokenFor(user, config), user: { id: user.id, name: user.name, email: user.email, role: user.role } } });
    } catch (error) { if (error.code === 11000) return res.status(409).json({ success: false, error: { message: 'An account with this email already exists' } }); next(error); }
  });

  router.post('/auth/partner-register', rateLimit({ windowMs: 15 * 60 * 1000, limit: 5, standardHeaders: 'draft-7', legacyHeaders: false }), async (req, res, next) => {
    try {
      const body = validate(partnerRegisterSchema, req.body);
      const user = await models.User.create({ ...body, email: body.email.toLowerCase(), passwordHash: await bcrypt.hash(body.password, 12), role: 'partner', partnerStatus: 'pending', partnerAvailable: false });
      res.status(201).json({ success: true, data: { token: tokenFor(user, config), user: { id: user.id, name: user.name, email: user.email, role: user.role, partnerStatus: user.partnerStatus, partnerStatusReason: user.partnerStatusReason, partnerAvailable: user.partnerAvailable, phone: user.phone, address: user.address, city: user.city, pinCode: user.pinCode, serviceArea: user.serviceArea, businessName: user.businessName, partnerType: user.partnerType, acceptedCategories: user.acceptedCategories, createdAt: user.createdAt } } });
    } catch (error) { if (error.code === 11000) return res.status(409).json({ success: false, error: { message: 'An account with this email already exists' } }); next(error); }
  });

  router.post('/auth/login', async (req, res, next) => {
    try {
      const body = validate(loginSchema, req.body);
      const user = await models.User.findOne({ email: body.email.toLowerCase() }).select('+passwordHash');
      if (!user || !user.active || !(await bcrypt.compare(body.password, user.passwordHash))) return res.status(401).json({ success: false, error: { message: 'Email or password is incorrect' } });
      res.json({ success: true, data: { token: tokenFor(user, config), user: { id: user.id, name: user.name, email: user.email, role: user.role, ...(user.role === 'partner' ? { partnerStatus: user.partnerStatus || 'approved', partnerStatusReason: user.partnerStatusReason, partnerAvailable: user.partnerAvailable, phone: user.phone, address: user.address, city: user.city, pinCode: user.pinCode, serviceArea: user.serviceArea, businessName: user.businessName, partnerType: user.partnerType, acceptedCategories: user.acceptedCategories, createdAt: user.createdAt } : {}) } } });
    } catch (error) { next(error); }
  });

  router.post('/auth/partner-setup', async (req, res, next) => {
    try {
      if (!config.partnerSetupKey || req.get('x-partner-setup-key') !== config.partnerSetupKey) return res.status(403).json({ success: false, error: { message: 'Forbidden' } });
      const body = validate(registerSchema, req.body);
      const user = await models.User.create({ ...body, email: body.email.toLowerCase(), passwordHash: await bcrypt.hash(body.password, 12), role: 'partner', partnerStatus: 'approved' });
      res.status(201).json({ success: true, data: { id: user.id, name: user.name, email: user.email, role: user.role } });
    } catch (error) { if (error.code === 11000) return res.status(409).json({ success: false, error: { message: 'An account with this email already exists' } }); next(error); }
  });

  router.get('/auth/me', auth(config), (req, res) => res.json({ success: true, data: { id: req.user.id, name: req.user.name, email: req.user.email, role: req.user.role, ...(req.user.role === 'partner' ? { partnerStatus: req.user.partnerStatus || 'approved', partnerStatusReason: req.user.partnerStatusReason, partnerAvailable: req.user.partnerAvailable, phone: req.user.phone, address: req.user.address, city: req.user.city, pinCode: req.user.pinCode, serviceArea: req.user.serviceArea, businessName: req.user.businessName, partnerType: req.user.partnerType, acceptedCategories: req.user.acceptedCategories, createdAt: req.user.createdAt } : {}) } }));

  router.get('/notifications', auth(config), async (req, res, next) => {
    try {
      const query = validate(historyQuerySchema, req.query);
      const filter = { userId: req.user.id };
      const [items, total, unreadCount] = await Promise.all([
        models.Notification.find(filter)
          .sort({ createdAt: -1, _id: -1 })
          .skip((query.page - 1) * query.limit)
          .limit(query.limit)
          .lean(),
        models.Notification.countDocuments(filter),
        models.Notification.countDocuments({ ...filter, isRead: false }),
      ]);
      res.json({
        success: true,
        data: {
          items: items.map((item) => ({
            id: item._id.toString(),
            type: item.type,
            title: item.title,
            message: item.message,
            relatedPickupId: item.relatedPickupId?.toString() || null,
            relatedRequestId: item.relatedPickupId?.toString() || null,
            isRead: item.isRead,
            createdAt: item.createdAt,
          })),
          unreadCount,
          pagination: { page: query.page, limit: query.limit, total, totalPages: Math.ceil(total / query.limit) },
        },
      });
    } catch (error) { next(error); }
  });

  router.patch('/notifications/read-all', auth(config), async (req, res, next) => {
    try {
      const result = await models.Notification.updateMany(
        { userId: req.user.id, isRead: false },
        { $set: { isRead: true } },
      );
      res.json({ success: true, data: { modifiedCount: result.modifiedCount } });
    } catch (error) { next(error); }
  });

  router.patch('/notifications/:id/read', auth(config), async (req, res, next) => {
    try {
      if (!validRequestId(req, res)) return;
      const notification = await models.Notification.findOneAndUpdate(
        { _id: req.params.id, userId: req.user.id },
        { $set: { isRead: true } },
        { new: true },
      ).lean();
      if (!notification) return res.status(404).json({ success: false, error: { message: 'Notification not found' } });
      res.json({ success: true, data: { id: notification._id.toString(), isRead: notification.isRead } });
    } catch (error) { next(error); }
  });

  router.get('/admin/partners', auth(config, 'admin'), async (req, res, next) => {
    try {
      const status = req.query.status ? validate(z.object({ status: z.enum(['pending', 'approved', 'rejected', 'suspended']) }).strict(), { status: req.query.status }).status : undefined;
      const partners = await models.User.find({ role: 'partner', ...(status ? { partnerStatus: status } : {}) }).select('name email phone address city pinCode serviceArea partnerStatus partnerStatusReason partnerAvailable createdAt updatedAt').sort({ createdAt: -1 }).limit(100).lean();
      res.json({ success: true, data: partners });
    } catch (error) { next(error); }
  });

  router.patch('/admin/partners/:id/status', auth(config, 'admin'), async (req, res, next) => {
    try {
      if (!validRequestId(req, res)) return;
      const body = validate(partnerApprovalSchema, req.body);
      const previous = await models.User.findOneAndUpdate({ _id: req.params.id, role: 'partner' }, { $set: { partnerStatus: body.status, partnerStatusReason: body.reason || '', partnerAvailable: body.status === 'approved' } }, { new: false }).select('role partnerStatus');
      if (!previous) return res.status(404).json({ success: false, error: { message: 'Partner account not found' } });
      const partner = await models.User.findById(req.params.id).select('name email phone address city pinCode serviceArea partnerStatus partnerStatusReason partnerAvailable');
      await models.PartnerApprovalAudit.create({ partner: partner.id, actor: req.user.id, from: previous.partnerStatus || 'approved', to: body.status, reason: body.reason || '' });
      res.json({ success: true, data: { id: partner.id, role: partner.role, partnerStatus: partner.partnerStatus, partnerStatusReason: partner.partnerStatusReason, partnerAvailable: partner.partnerAvailable } });
    } catch (error) { next(error); }
  });

  router.get('/admin/dashboard/stats', auth(config, 'admin'), async (_req, res, next) => {
    try {
      const [customers, partners, pendingPartners, approvedPartners, rejectedPartners, pickups, completedPickups] = await Promise.all([
        models.User.countDocuments({ role: 'customer' }),
        models.User.countDocuments({ role: 'partner' }),
        models.User.countDocuments({ role: 'partner', partnerStatus: 'pending' }),
        models.User.countDocuments({ role: 'partner', $or: [{ partnerStatus: 'approved' }, { partnerStatus: { $exists: false } }] }),
        models.User.countDocuments({ role: 'partner', partnerStatus: 'rejected' }),
        models.PickupRequest.countDocuments({}),
        models.PickupRequest.countDocuments({ status: 'Completed' }),
      ]);
      res.json({ success: true, data: { customers, partners, pendingPartners, approvedPartners, rejectedPartners, pickups, completedPickups } });
    } catch (error) { next(error); }
  });

  router.get('/admin/customers', auth(config, 'admin'), async (req, res, next) => {
    try {
      const query = validate(adminListQuerySchema.omit({ status: true }), req.query);
      const filter = { role: 'customer' };
      if (query.search) {
        const escaped = escapeRegExp(query.search);
        filter.$or = [{ name: { $regex: escaped, $options: 'i' } }, { email: { $regex: escaped, $options: 'i' } }];
      }
      const [items, total] = await Promise.all([
        models.User.find(filter).select('name email active createdAt').sort({ createdAt: -1 }).skip((query.page - 1) * query.limit).limit(query.limit).lean(),
        models.User.countDocuments(filter),
      ]);
      res.json({ success: true, data: { items, pagination: { page: query.page, limit: query.limit, total, totalPages: Math.ceil(total / query.limit) } } });
    } catch (error) { next(error); }
  });

  router.get('/admin/pickups', auth(config, 'admin'), async (req, res, next) => {
    try {
      const query = validate(adminListQuerySchema, req.query);
      const filter = query.status ? { status: query.status } : {};
      if (query.search) {
        const escaped = escapeRegExp(query.search);
        const matchingUsers = await models.User.find({ role: { $in: ['customer', 'partner'] }, $or: [{ name: { $regex: escaped, $options: 'i' } }, { email: { $regex: escaped, $options: 'i' } }] }).select('_id').lean();
        const userIds = matchingUsers.map((user) => user._id);
        filter.$or = [{ customer: { $in: userIds } }, { partner: { $in: userIds } }, { 'item.name': { $regex: escaped, $options: 'i' } }];
      }
      const [items, total] = await Promise.all([
        models.PickupRequest.find(filter).select('item pickup status customer partner history createdAt updatedAt').populate('customer', 'name email').populate('partner', 'name email phone').sort({ updatedAt: -1 }).skip((query.page - 1) * query.limit).limit(query.limit).lean(),
        models.PickupRequest.countDocuments(filter),
      ]);
      res.json({ success: true, data: { items, pagination: { page: query.page, limit: query.limit, total, totalPages: Math.ceil(total / query.limit) } } });
    } catch (error) { next(error); }
  });

  router.post('/requests', auth(config, 'customer'), async (req, res, next) => {
    try {
      const body = validate(createSchema, req.body);
      const preferredPartnerId = body.pickup.preferredPartnerId;
      if (preferredPartnerId) {
        if (!mongoose.isValidObjectId(preferredPartnerId)) {
          return res.status(400).json({ success: false, error: { message: 'Invalid collection partner' } });
        }
        const partner = await models.User.findOne({
          _id: preferredPartnerId,
          role: 'partner',
          active: true,
          partnerStatus: 'approved',
          partnerAvailable: true,
        }).select('_id');
        if (!partner) {
          return res.status(409).json({ success: false, error: { message: 'This collection partner is no longer available. Choose another partner.' } });
        }
      }
      const { preferredPartnerId: _preferredPartnerId, ...pickup } = body.pickup;
      const request = await models.PickupRequest.create({
        ...body,
        pickup,
        ...(preferredPartnerId ? { preferredPartner: preferredPartnerId } : {}),
        customer: req.user.id,
        status: 'Submitted',
        history: [{ from: null, to: 'Submitted', actor: req.user.id, at: new Date() }],
      });
      if (preferredPartnerId) {
        await createNotification(models, pickupNotification({
          userId: preferredPartnerId,
          pickupId: request._id,
          type: 'pickup_assigned',
          title: 'Preferred pickup assigned',
          message: 'A customer selected you for a pickup request.',
          eventKey: `${request._id}:preferred-assignment:${preferredPartnerId}`,
        }));
      } else {
        await notifyEligiblePartners(request, {
          type: 'pickup_available',
          title: 'New pickup available',
          message: 'A new pickup request is available to review.',
          event: 'pickup-available',
        });
      }
      res.status(201).json({ success: true, data: request });
    } catch (error) { next(error); }
  });

  router.get('/requests/mine', auth(config, 'customer'), async (req, res, next) => {
    try { const data = await models.PickupRequest.find({ customer: req.user.id }).sort({ createdAt: -1 }).limit(100).populate('partner', 'name email phone'); res.json({ success: true, data }); } catch (error) { next(error); }
  });

  router.post('/requests/:id/cancel', auth(config, 'customer'), async (req, res, next) => {
    try {
      if (!validRequestId(req, res)) return;
      const body = validate(cancellationSchema, req.body || {});
      const note = body.reason || 'Cancelled by customer';
      const current = await models.PickupRequest.findOne({ _id: req.params.id, customer: req.user.id }).select('status');
      if (!current) {
        const exists = await models.PickupRequest.exists({ _id: req.params.id });
        return res.status(exists ? 403 : 404).json({ success: false, error: { message: exists ? 'Forbidden' : 'Request not found' } });
      }
      if (!['Submitted', 'Accepted'].includes(current.status)) {
        return res.status(409).json({ success: false, error: { message: 'This request can no longer be cancelled' } });
      }
      const pickup = await models.PickupRequest.findOneAndUpdate(
        { _id: req.params.id, customer: req.user.id, status: current.status },
        { $set: { status: 'Cancelled' }, $push: { history: { from: current.status, to: 'Cancelled', actor: req.user.id, at: new Date(), note } } },
        { new: true, runValidators: true },
      );
      if (!pickup) {
        return res.status(409).json({ success: false, error: { message: 'This request can no longer be cancelled' } });
      }
      const notices = [createNotification(models, pickupNotification({
        userId: pickup.customer, pickupId: pickup._id, type: 'pickup_cancelled',
        title: 'Pickup cancelled', message: 'Your pickup request has been cancelled.',
        eventKey: `${pickup._id}:customer-cancelled`,
      }))];
      if (pickup.partner) notices.push(createNotification(models, pickupNotification({
        userId: pickup.partner, pickupId: pickup._id, type: 'pickup_cancelled',
        title: 'Pickup cancelled', message: 'A pickup assigned to you was cancelled by the customer.',
        eventKey: `${pickup._id}:partner-cancelled`,
      })));
      await Promise.all(notices);
      await pickup.populate('partner', 'name email phone');
      return res.json({ success: true, data: pickup });
    } catch (error) { next(error); }
  });

  router.get('/partner/requests/eligible', auth(config, 'partner'), async (req, res, next) => {
    try {
      if (!req.user.partnerAvailable) return res.json({ success: true, data: [] });
      const requests = await models.PickupRequest.find({
        status: 'Submitted',
        partner: null,
        rejectedBy: { $ne: req.user.id },
        $or: [{ preferredPartner: null }, { preferredPartner: req.user.id }],
      }).sort({ createdAt: 1 }).limit(100).lean();
      const data = requests.map((request) => ({
        ...request,
        item: { category: request.item.category, name: request.item.name, condition: request.item.condition, quantity: request.item.quantity },
        pickup: { preferredDate: request.pickup.preferredDate, preferredTime: request.pickup.preferredTime },
      }));
      res.json({ success: true, data });
    } catch (error) { next(error); }
  });

  router.get('/partner/requests/mine', auth(config, 'partner'), async (req, res, next) => {
    try { const data = await models.PickupRequest.find({ partner: req.user.id, status: { $ne: 'Cancelled' } }).sort({ updatedAt: -1 }).limit(100).populate('partner', 'name'); res.json({ success: true, data }); } catch (error) { next(error); }
  });

  router.post('/partner/requests/:id/reject', auth(config, 'partner'), async (req, res, next) => {
    try {
      if (!validRequestId(req, res)) return;
      const body = validate(partnerRejectSchema, req.body || {});
      const beforeDecline = await models.PickupRequest.findOne({
        _id: req.params.id,
        status: 'Submitted',
        partner: null,
        rejectedBy: { $ne: req.user.id },
      }).select('preferredPartner');
      if (!beforeDecline) return res.status(409).json({ success: false, error: { message: 'Request is no longer available to decline' } });
      const result = await models.PickupRequest.updateOne(
        { _id: req.params.id, status: 'Submitted', partner: null, rejectedBy: { $ne: req.user.id } },
        {
          $set: { preferredPartner: null },
          $addToSet: { rejectedBy: req.user.id },
          $push: { history: { from: 'Submitted', to: 'Submitted', actor: req.user.id, at: new Date(), note: body.reason || 'Partner declined the request' } },
        },
      );
      if (result.modifiedCount !== 1) return res.status(409).json({ success: false, error: { message: 'Request is no longer available to decline' } });
      const pickup = await models.PickupRequest.findById(req.params.id);
      if (beforeDecline.preferredPartner) {
        await createNotification(models, pickupNotification({
          userId: pickup.customer,
          pickupId: pickup._id,
          type: 'pickup_released',
          title: 'Pickup returned to the partner pool',
          message: 'A partner declined your request. It is available for another partner to accept.',
          eventKey: `${pickup._id}:preferred-partner-declined:${req.user.id}`,
        }));
      }
      await notifyEligiblePartners(pickup, {
        type: 'pickup_released',
        title: 'Pickup available again',
        message: 'A pickup request has returned to the partner pool.',
        event: 'pickup-released',
      });
      res.json({ success: true, data: { id: req.params.id, declined: true } });
    } catch (error) { next(error); }
  });

  router.get('/partner/profile', auth(config, 'partner', { allowUnapprovedPartner: true }), (req, res) => res.json({ success: true, data: { id: req.user.id, name: req.user.name, email: req.user.email, phone: req.user.phone, address: req.user.address, city: req.user.city, pinCode: req.user.pinCode, serviceArea: req.user.serviceArea, partnerStatus: req.user.partnerStatus || 'approved', partnerStatusReason: req.user.partnerStatusReason, partnerAvailable: req.user.partnerAvailable, businessName: req.user.businessName, partnerType: req.user.partnerType, acceptedCategories: req.user.acceptedCategories, createdAt: req.user.createdAt } }));

  router.patch('/partner/profile', auth(config, 'partner', { allowUnapprovedPartner: true }), async (req, res, next) => {
    try {
      const body = validate(partnerProfileSchema, req.body);
      const profile = await models.User.findOneAndUpdate({ _id: req.user.id, role: 'partner' }, { $set: { name: body.name, phone: body.phone, address: body.address, city: body.city, pinCode: body.pinCode, serviceArea: body.serviceArea, businessName: body.businessName || '', partnerType: body.partnerType || '', acceptedCategories: body.acceptedCategories || [], partnerAvailable: req.user.partnerStatus === 'approved' && body.partnerAvailable } }, { new: true }).select('name email phone address city pinCode serviceArea partnerStatus partnerStatusReason partnerAvailable businessName partnerType acceptedCategories createdAt');
      res.json({ success: true, data: profile });
    } catch (error) { next(error); }
  });

  router.post('/partner/requests/:id/accept', auth(config, 'partner'), async (req, res, next) => {
    try {
      if (!validRequestId(req, res)) return;
      if (!req.user.partnerAvailable) return res.status(409).json({ success: false, error: { message: 'Set your partner availability before accepting pickups' } });
      const result = await models.PickupRequest.updateOne({
        _id: req.params.id,
        status: 'Submitted',
        partner: null,
        rejectedBy: { $ne: req.user.id },
        $or: [{ preferredPartner: null }, { preferredPartner: req.user.id }],
      }, { $set: { partner: req.user.id, status: 'Accepted' }, $push: { history: { from: 'Submitted', to: 'Accepted', actor: req.user.id, at: new Date() } } });
      if (result.modifiedCount !== 1) return res.status(409).json({ success: false, error: { message: 'Request is no longer available' } });
      const pickup = await models.PickupRequest.findById(req.params.id);
      await createNotification(models, pickupNotification({
        userId: pickup.customer,
        pickupId: pickup._id,
        type: 'pickup_accepted',
        title: 'Pickup accepted',
        message: `${req.user.name} accepted your pickup request.`,
        eventKey: `${pickup._id}:accepted`,
      }));
      res.json({ success: true, data: pickup });
    } catch (error) { next(error); }
  });

  router.get('/requests/:id', auth(config), async (req, res, next) => {
    try {
      if (!validRequestId(req, res)) return;
      const request = await models.PickupRequest.findById(req.params.id).populate('partner', 'name email phone');
      if (!request) return res.status(404).json({ success: false, error: { message: 'Request not found' } });
      const owns = request.customer.toString() === req.user.id;
      const assigned = request.partner && request.partner.id === req.user.id;
      if (!owns && !assigned) return res.status(403).json({ success: false, error: { message: 'Forbidden' } });
      res.json({ success: true, data: request });
    } catch (error) { next(error); }
  });

  router.patch('/partner/requests/:id/status', auth(config, 'partner'), async (req, res, next) => {
    try {
      if (!validRequestId(req, res)) return;
      const body = validate(statusSchema, req.body);
      const request = await models.PickupRequest.findOne({ _id: req.params.id, partner: req.user.id });
      if (!request) return res.status(404).json({ success: false, error: { message: 'Assigned request not found' } });
      const allowed = { Accepted: 'Collected', Collected: 'ReceivedForProcessing', ReceivedForProcessing: 'Completed' };
      if (allowed[request.status] !== body.status) return res.status(409).json({ success: false, error: { message: 'Status transition is not permitted' } });
      const result = await models.PickupRequest.updateOne({ _id: request.id, partner: req.user.id, status: request.status }, { $set: { status: body.status }, $push: { history: { from: request.status, to: body.status, actor: req.user.id, at: new Date(), note: body.note || '' } } });
      if (result.modifiedCount !== 1) return res.status(409).json({ success: false, error: { message: 'Request changed; refresh and try again' } });
      const notificationByStatus = {
        Collected: {
          type: 'pickup_collected', title: 'Item collected',
          message: 'Your item was marked as collected by the partner.',
        },
        ReceivedForProcessing: {
          type: 'pickup_processing', title: 'Received for processing',
          message: 'The partner marked your item as received for processing.',
        },
        Completed: {
          type: 'pickup_completed', title: 'Pickup process completed',
          message: 'The partner marked the pickup process as complete.',
        },
      };
      const notice = notificationByStatus[body.status];
      await createNotification(models, pickupNotification({
        userId: request.customer,
        pickupId: request._id,
        ...notice,
        eventKey: `${request._id}:${notice.type}`,
      }));
      res.json({ success: true, data: await models.PickupRequest.findById(request.id) });
    } catch (error) { next(error); }
  });

  router.use(makeMarketRateRouter(models, config));
  return router;
};
