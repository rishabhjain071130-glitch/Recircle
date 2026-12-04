const { before, after, beforeEach, test } = require('node:test');
const assert = require('node:assert/strict');
const mongoose = require('mongoose');
const bcrypt = require('bcryptjs');
const { MongoMemoryServer } = require('mongodb-memory-server');
const request = require('supertest');
const jwt = require('jsonwebtoken');
const { User, PickupRequest, AnalysisRecord, MarketRate, MarketRateAudit, MarketRateHistory, PartnerApprovalAudit, Notification } = require('../src/models');
const { createApp } = require('../src/app');
const { getConfig, validateConfig } = require('../src/config');
const { utcTodayInIndia } = require('../src/market_rates');
const { seedDemoRatesForModels, assertDemoMode } = require('../scripts/seed_demo_rates');

process.env.MONGOMS_DOWNLOAD_DIR = require('node:path').join(__dirname, '..', '.mongo-cache');

let mongo;
let testDbPath;
let app;
let provisionApp;
let providerBehavior;
let authTestIp = 1;
const analysisFixture = {
  itemName: 'Old laptop', category: 'electronics', likelyMaterials: ['metal', 'plastic'],
  visibleCondition: 'worn', reusePotential: 'uncertain', confidence: 0.72,
  uncertaintyNotes: ['Internal function cannot be determined from a photo.'],
  reuseSuggestions: [], recyclingRecommendation: 'Check local e-waste guidance.',
  safetyNotes: ['Do not use a visibly damaged battery.'], explanation: 'A laptop is visible.',
};
const config = { jwtSecret: 'test-only-secret-that-is-longer-than-thirty-two-chars', jwtExpiresIn: '1h', corsOrigins: [], partnerSetupKey: 'test-setup-key', demoMode: true };
const provisionConfig = {
  ...config,
  adminProvisioningEnabled: true,
  adminProvisioningSecret: 'test-provisioning-secret-that-is-at-least-32-bytes-long',
  adminProvisioningEmail: 'new-admin@example.com',
  adminProvisioningName: 'New Admin',
  adminProvisioningPassword: 'provisioned-password-123',
};

before(async () => {
  testDbPath = await require('node:fs/promises').mkdtemp(require('node:path').join(__dirname, '..', '.mongo-cache', 'api-test-'));
  mongo = await MongoMemoryServer.create({ instance: { dbPath: testDbPath } });
  await mongoose.connect(mongo.getUri());
  providerBehavior = async () => analysisFixture;
  app = createApp({ config, models: { User, PickupRequest, AnalysisRecord, MarketRate, MarketRateAudit, MarketRateHistory, PartnerApprovalAudit, Notification }, analyzeImage: (...args) => providerBehavior(...args) });
  provisionApp = createApp({ config: provisionConfig, models: { User, PickupRequest, AnalysisRecord, MarketRate, MarketRateAudit, MarketRateHistory, PartnerApprovalAudit, Notification }, analyzeImage: (...args) => providerBehavior(...args) });
});
after(async () => {
  await mongoose.disconnect();
  if (mongo) await mongo.stop();
  if (testDbPath) await require('node:fs/promises').rm(testDbPath, { recursive: true, force: true });
});
beforeEach(async () => { providerBehavior = async () => analysisFixture; await User.deleteMany({}); await PickupRequest.deleteMany({}); await AnalysisRecord.deleteMany({}); await MarketRate.deleteMany({}); await MarketRateAudit.deleteMany({}); await MarketRateHistory.deleteMany({}); await PartnerApprovalAudit.deleteMany({}); await Notification.deleteMany({}); });

async function register(name, email, role = 'customer') {
  const ip = `198.51.100.${(authTestIp++ % 200) + 1}`;
  if (role === 'partner') {
    const result = await request(app).post('/api/v1/auth/partner-setup').set('x-forwarded-for', ip).set('x-partner-setup-key', config.partnerSetupKey).send({ name, email, password: 'secure-pass-123' });
    assert.equal(result.status, 201);
  } else {
    const result = await request(app).post('/api/v1/auth/register').set('x-forwarded-for', ip).send({ name, email, password: 'secure-pass-123' });
    assert.equal(result.status, 201);
  }
  const login = await request(app).post('/api/v1/auth/login').set('x-forwarded-for', ip).send({ email, password: 'secure-pass-123' });
  assert.equal(login.status, 200);
  return login.body.data.token;
}

test('health endpoint reports database connectivity', async () => {
  assert.equal(app.get('trust proxy'), 1);
  const response = await request(app).get('/api/v1/health');
  assert.equal(response.status, 200);
  assert.deepEqual(response.body.data, {
    status: 'ok', database: 'connected', analysisConfigured: false,
  });
});

test('health exposes only safe Render branch and commit metadata', async () => {
  const previousBranch = process.env.RENDER_GIT_BRANCH;
  const previousCommit = process.env.RENDER_GIT_COMMIT;
  process.env.RENDER_GIT_BRANCH = 'main';
  process.env.RENDER_GIT_COMMIT = '0123456789abcdef';
  try {
    const response = await request(app).get('/api/v1/health');
    assert.equal(response.status, 200);
    assert.equal(response.body.data.branch, 'main');
    assert.equal(response.body.data.commit, '0123456789abcdef');
    assert.equal(response.body.data.analysisConfigured, false);
    assert.equal(JSON.stringify(response.body).includes('secret'), false);
  } finally {
    if (previousBranch === undefined) delete process.env.RENDER_GIT_BRANCH;
    else process.env.RENDER_GIT_BRANCH = previousBranch;
    if (previousCommit === undefined) delete process.env.RENDER_GIT_COMMIT;
    else process.env.RENDER_GIT_COMMIT = previousCommit;
  }
});

test('admin provisioning is disabled when its secret is missing', async () => {
  const disabledApp = createApp({ config: { ...provisionConfig, adminProvisioningSecret: '' }, models: { User } });
  const response = await request(disabledApp).post('/api/v1/admin/provision').set('x-admin-provisioning-secret', provisionConfig.adminProvisioningSecret).send({});
  assert.equal(response.status, 404);
  assert.equal(await User.countDocuments(), 0);
});

test('admin provisioning rejects an incorrect secret', async () => {
  const response = await request(provisionApp).post('/api/v1/admin/provision').set('x-admin-provisioning-secret', 'incorrect-secret').send({});
  assert.equal(response.status, 403);
  assert.equal(await User.countDocuments(), 0);
});

test('admin provisioning rejects a missing request secret', async () => {
  const response = await request(provisionApp).post('/api/v1/admin/provision').send({});
  assert.equal(response.status, 403);
  assert.equal(await User.countDocuments(), 0);
});

test('admin provisioning refuses when an admin already exists', async () => {
  await User.create({ name: 'Existing Admin', email: 'existing-admin@example.com', passwordHash: 'hash', role: 'admin' });
  const response = await request(provisionApp).post('/api/v1/admin/provision').set('x-admin-provisioning-secret', provisionConfig.adminProvisioningSecret).send({});
  assert.equal(response.status, 409);
  assert.equal(await User.countDocuments({ role: 'admin' }), 1);
});

test('admin provisioning refuses when the configured email belongs to another user', async () => {
  await User.create({ name: 'Existing Customer', email: provisionConfig.adminProvisioningEmail, passwordHash: 'hash', role: 'customer' });
  const response = await request(provisionApp).post('/api/v1/admin/provision').set('x-admin-provisioning-secret', provisionConfig.adminProvisioningSecret).send({});
  assert.equal(response.status, 409);
  assert.equal(await User.countDocuments(), 1);
  assert.equal(await User.countDocuments({ role: 'admin' }), 0);
});

test('admin provisioning creates one admin and refuses repeated requests', async () => {
  const first = await request(provisionApp).post('/api/v1/admin/provision').set('x-admin-provisioning-secret', provisionConfig.adminProvisioningSecret).send({ role: 'customer', email: 'attacker@example.com' });
  assert.equal(first.status, 201);
  const admin = await User.findOne({ role: 'admin' }).select('+passwordHash');
  assert.equal(admin.email, provisionConfig.adminProvisioningEmail);
  assert.equal(admin.name, provisionConfig.adminProvisioningName);
  assert.equal(admin.active, true);
  assert.equal(await bcrypt.compare(provisionConfig.adminProvisioningPassword, admin.passwordHash), true);
  const second = await request(provisionApp).post('/api/v1/admin/provision').set('x-admin-provisioning-secret', provisionConfig.adminProvisioningSecret).send({});
  assert.equal(second.status, 409);
  assert.equal(await User.countDocuments({ role: 'admin' }), 1);
});

test('market rates require backend admin role and expose only published demo sheets', async () => {
  const customerToken = await register('Customer', 'rates-customer@example.com');
  const partnerToken = await register('Partner', 'rates-partner@example.com', 'partner');
  assert.equal((await request(app).post('/api/v1/admin/market-rates').send({})).status, 401);
  assert.equal((await request(app).get('/api/v1/admin/market-rates').set('Authorization', `Bearer ${customerToken}`)).status, 403);
  assert.equal((await request(app).post('/api/v1/admin/market-rates').set('Authorization', `Bearer ${partnerToken}`).send({})).status, 403);
  const admin = await User.create({ name: 'Admin', email: 'rates-admin@example.com', passwordHash: 'hashed', role: 'admin' });
  const adminToken = jwt.sign({ sub: admin.id, role: 'customer' }, config.jwtSecret, { expiresIn: '1h' });
  const body = { effectiveDate: utcTodayInIndia(), scope: 'IN', materials: [{ materialId: 'copper', name: 'Copper', minimum: 100, maximum: 120, indicative: 110 }] };
  const draft = await request(app).post('/api/v1/admin/market-rates').set('Authorization', `Bearer ${adminToken}`).send(body);
  assert.equal(draft.status, 201);
  assert.equal(draft.body.data.isDemo, true);
  assert.equal((await request(app).get('/api/v1/market-rates')).body.data, null);
  const published = await request(app).post(`/api/v1/admin/market-rates/${draft.body.data._id}/publish`).set('Authorization', `Bearer ${adminToken}`).send({});
  assert.equal(published.status, 200);
  assert.equal((await request(app).get('/api/v1/market-rates')).body.data.materials[0].indicative, 110);
  const correction = await request(app).patch(`/api/v1/admin/market-rates/${draft.body.data._id}`).set('Authorization', `Bearer ${adminToken}`).send({ ...body, materials: [{ ...body.materials[0], maximum: 125, indicative: 112 }] });
  assert.equal(correction.status, 200);
  assert.equal(await MarketRateAudit.countDocuments({ action: 'corrected' }), 1);
  assert.equal(await MarketRateHistory.countDocuments({ action: 'corrected' }), 1);
  assert.equal((await MarketRateAudit.findOne({ action: 'corrected' })).snapshot.materials[0].maximum, 120);
  assert.equal((await request(app).get('/api/v1/market-rates')).body.data.materials[0].maximum, 125);
});

test('market rate validation, duplicate dates, and unpublish audit are enforced', async () => {
  const admin = await User.create({ name: 'Admin', email: 'admin-validation@example.com', passwordHash: 'hashed', role: 'admin' });
  const token = jwt.sign({ sub: admin.id }, config.jwtSecret, { expiresIn: '1h' });
  const base = { effectiveDate: utcTodayInIndia(), materials: [{ materialId: 'copper', name: 'Copper', minimum: 100, maximum: 90, indicative: 95 }] };
  const invalid = await request(app).post('/api/v1/admin/market-rates').set('Authorization', `Bearer ${token}`).send(base);
  assert.equal(invalid.status, 400);
  const valid = { ...base, materials: [{ ...base.materials[0], maximum: 120, indicative: 110 }] };
  const created = await request(app).post('/api/v1/admin/market-rates').set('Authorization', `Bearer ${token}`).send(valid);
  assert.equal(created.status, 201);
  assert.equal((await request(app).post('/api/v1/admin/market-rates').set('Authorization', `Bearer ${token}`).send(valid)).status, 409);
  const id = created.body.data._id;
  await request(app).post(`/api/v1/admin/market-rates/${id}/publish`).set('Authorization', `Bearer ${token}`).send({});
  const unpublished = await request(app).post(`/api/v1/admin/market-rates/${id}/unpublish`).set('Authorization', `Bearer ${token}`).send({ reason: 'Demo correction review' });
  assert.equal(unpublished.status, 200);
  assert.equal((await request(app).get('/api/v1/market-rates')).body.data, null);
  assert.equal(await MarketRateAudit.countDocuments({ action: 'unpublished', reason: 'Demo correction review' }), 1);
  assert.equal(await MarketRateHistory.countDocuments({ action: 'unpublished' }), 1);
});

test('demo seed is gated and idempotent without replacing edited sheets', async () => {
  assert.throws(() => assertDemoMode({ DEMO_MODE: 'false' }), /disabled/);
  const admin = await User.create({ name: 'Seed Admin', email: 'seed-admin@example.com', passwordHash: 'hashed', role: 'admin' });
  const models = { User, MarketRate, MarketRateHistory, MarketRateAudit };
  const today = utcTodayInIndia();
  assert.equal(await seedDemoRatesForModels(models, today), 5);
  assert.equal(await MarketRate.countDocuments({ isDemo: true }), 5);
  const edited = await MarketRate.findOne({ effectiveDate: today });
  edited.materials[0].indicative = 702;
  await edited.save();
  assert.equal(await seedDemoRatesForModels(models, today), 0);
  assert.equal((await MarketRate.findById(edited.id)).materials[0].indicative, 702);
  assert.ok(await MarketRate.exists({ status: 'scheduled', effectiveDate: { $gt: today } }));
  assert.ok(await MarketRateHistory.exists({ action: 'published' }));
  assert.equal(admin.role, 'admin');
});

test('startup rejects missing database and weak JWT configuration', () => {
  assert.throws(() => validateConfig(getConfig({})), /MONGODB_URI/);
  assert.throws(() => validateConfig({ mongoUri: 'mongodb://localhost/test', jwtSecret: 'short', port: 3000 }), /JWT_SECRET/);
});

test('analysis requires authentication and validates actual image type and size', async () => {
  const jpeg = Buffer.from([0xff, 0xd8, 0xff, 1, 2, 3]);
  assert.equal((await request(app).post('/api/v1/analysis').set('Content-Type', 'image/jpeg').send(jpeg)).status, 401);
  const token = await register('Scan User', 'scan@example.com');
  const missing = await request(app).post('/api/v1/analysis').set('Authorization', `Bearer ${token}`).set('Content-Type', 'image/jpeg').send(Buffer.alloc(0));
  assert.equal(missing.status, 400);
  assert.equal(missing.body.error.code, 'INVALID_IMAGE');
  assert.equal(missing.headers['x-request-id'], missing.body.requestId);
  const mismatch = await request(app).post('/api/v1/analysis').set('Authorization', `Bearer ${token}`).set('Content-Type', 'image/png').send(jpeg);
  assert.equal(mismatch.status, 400);
  const tooLarge = await request(app).post('/api/v1/analysis').set('Authorization', `Bearer ${token}`).set('Content-Type', 'image/jpeg').send(Buffer.concat([jpeg, Buffer.alloc(8 * 1024 * 1024)]));
  assert.equal(tooLarge.status, 413);
});

test('analysis validates provider output, saves result without image, and scopes history to caller', async () => {
  const token = await register('Scan User', 'scan@example.com');
  let received;
  providerBehavior = async (input) => { received = input; return analysisFixture; };
  const response = await request(app).post('/api/v1/analysis').set('Authorization', `Bearer ${token}`).set('Content-Type', 'image/jpeg').send(Buffer.from([0xff, 0xd8, 0xff, 1]));
  assert.equal(response.status, 201);
  assert.equal(response.body.data.itemName, 'Old laptop');
  assert.equal(received.mimeType, 'image/jpeg');
  assert.equal(received.image.length, 4);
  const record = await AnalysisRecord.findById(response.body.data.analysisId).lean();
  assert.equal(record.result.itemName, 'Old laptop');
  assert.equal(Object.hasOwn(record, 'image'), false);
  const otherToken = await register('Other User', 'other-scan@example.com');
  const history = await request(app).get('/api/v1/analysis/history').set('Authorization', `Bearer ${otherToken}`);
  assert.equal(history.status, 200);
  assert.deepEqual(history.body.data.items, []);
  assert.equal(history.body.data.pagination.total, 0);
  const ownHistory = await request(app).get('/api/v1/analysis/history').set('Authorization', `Bearer ${token}`);
  assert.equal(ownHistory.body.data.items.length, 1);
  assert.equal(ownHistory.body.data.items[0].id, response.body.data.analysisId);
  const detail = await request(app).get(`/api/v1/analysis/history/${response.body.data.analysisId}`).set('Authorization', `Bearer ${token}`);
  assert.equal(detail.status, 200);
  assert.equal(detail.body.data.itemName, 'Old laptop');
  assert.equal((await request(app).get(`/api/v1/analysis/history/${response.body.data.analysisId}`).set('Authorization', `Bearer ${otherToken}`)).status, 404);
  assert.equal((await request(app).get(`/api/v1/analysis/history/${response.body.data.analysisId}`)).status, 401);
  assert.equal((await request(app).get('/api/v1/analysis/history/not-an-id').set('Authorization', `Bearer ${token}`)).status, 400);
  assert.equal((await request(app).get('/api/v1/analysis/history')).status, 401);
});

test('analysis history validates pagination and returns only the requested page', async () => {
  const token = await register('History User', 'history@example.com');
  for (let index = 0; index < 3; index += 1) {
    await AnalysisRecord.create({ user: (await User.findOne({ email: 'history@example.com' })).id, result: { ...analysisFixture, itemName: `Item ${index}` } });
  }
  const first = await request(app).get('/api/v1/analysis/history?page=1&limit=2').set('Authorization', `Bearer ${token}`);
  assert.equal(first.status, 200);
  assert.equal(first.body.data.items.length, 2);
  assert.deepEqual(first.body.data.pagination, { page: 1, limit: 2, total: 3, totalPages: 2 });
  const second = await request(app).get('/api/v1/analysis/history?page=2&limit=2').set('Authorization', `Bearer ${token}`);
  assert.equal(second.body.data.items.length, 1);
  assert.equal(second.body.data.items[0].itemName, 'Item 0');
  assert.equal((await request(app).get('/api/v1/analysis/history?page=0').set('Authorization', `Bearer ${token}`)).status, 400);
  assert.equal((await request(app).get('/api/v1/analysis/history?limit=51').set('Authorization', `Bearer ${token}`)).status, 400);
  assert.equal((await request(app).get('/api/v1/analysis/history?extra=true').set('Authorization', `Bearer ${token}`)).status, 400);
});

test('malformed provider schema is returned as a sanitized error and is not saved', async () => {
  const token = await register('Scan User', 'bad-result@example.com');
  providerBehavior = async () => ({ itemName: 'untrusted raw provider output' });
  const response = await request(app).post('/api/v1/analysis').set('Authorization', `Bearer ${token}`).set('Content-Type', 'image/jpeg').send(Buffer.from([0xff, 0xd8, 0xff]));
  assert.equal(response.status, 502);
  assert.equal(response.body.error.message, 'The image analysis provider returned an unreadable result.');
  assert.equal(await AnalysisRecord.countDocuments(), 0);
});

test('Gemini failure categories are returned safely with a correlation ID', async () => {
  const token = await register('Scan User', 'provider-error@example.com');
  providerBehavior = async () => { const error = new Error('private provider response'); error.name = 'GeminiProviderError'; error.status = 503; error.category = 'quota'; throw error; };
  const response = await request(app).post('/api/v1/analysis').set('Authorization', `Bearer ${token}`).set('Content-Type', 'image/jpeg').send(Buffer.from([0xff, 0xd8, 0xff]));
  assert.equal(response.status, 503);
  assert.equal(response.body.error.code, 'GEMINI_QUOTA');
  assert.equal(response.body.error.message.includes('private'), false);
  assert.equal(response.headers['x-request-id'], response.body.requestId);
});

test('customer cannot select partner role and passwords are hashed', async () => {
  const response = await request(app).post('/api/v1/auth/register').send({ name: 'Riya', email: 'RIYA@example.com', password: 'secure-pass-123', role: 'partner' });
  assert.equal(response.status, 400);
  const adminRegistration = await request(app).post('/api/v1/auth/register').send({ name: 'Attacker', email: 'attacker@example.com', password: 'secure-pass-123', role: 'admin' });
  assert.equal(adminRegistration.status, 400);
  const token = await register('Riya', 'RIYA@example.com');
  const login = await request(app).post('/api/v1/auth/login').send({ email: 'riya@example.com', password: 'secure-pass-123' });
  assert.equal(Object.hasOwn(login.body.data.user, 'passwordHash'), false);
  assert.equal((await request(app).get('/api/v1/partner/requests/eligible').set('Authorization', `Bearer ${token}`)).status, 403);
  assert.equal((await request(app).get('/api/v1/auth/me').set('Authorization', 'Bearer invalid-token')).status, 401);
  const expired = jwt.sign({ sub: '000000000000000000000000' }, config.jwtSecret, { expiresIn: -1 });
  assert.equal((await request(app).get('/api/v1/auth/me').set('Authorization', `Bearer ${expired}`)).status, 401);
  const user = await User.findOne({ email: 'riya@example.com' }).select('+passwordHash');
  assert.notEqual(user.passwordHash, 'secure-pass-123');
  assert.equal((await request(app).get('/api/v1/auth/me').set('Authorization', `Bearer ${token}`)).body.data.role, 'customer');
});

test('admin signs in through the existing login and credentials are validated', async () => {
  const admin = await User.create({
    name: 'Verified Admin', email: 'verified-admin@example.com',
    passwordHash: await bcrypt.hash('admin-password-123', 12), role: 'admin',
  });
  const invalid = await request(app).post('/api/v1/auth/login').send({
    email: admin.email, password: 'wrong-password',
  });
  assert.equal(invalid.status, 401);
  const login = await request(app).post('/api/v1/auth/login').send({
    email: admin.email, password: 'admin-password-123',
  });
  assert.equal(login.status, 200);
  assert.equal(login.body.data.user.role, 'admin');
  assert.equal(Object.hasOwn(login.body.data.user, 'passwordHash'), false);
  const identity = await request(app).get('/api/v1/auth/me')
    .set('Authorization', `Bearer ${login.body.data.token}`);
  assert.equal(identity.status, 200);
  assert.equal(identity.body.data.role, 'admin');
});

test('partner registration is pending until an authenticated admin approves it', async () => {
  const registration = await request(app).post('/api/v1/auth/partner-register').send({
    name: 'New Partner', email: 'new-partner@example.com', phone: '+911234567890', password: 'secure-pass-123',
    address: '14 Green Street', city: 'Delhi', pinCode: '110001', serviceArea: 'Central Delhi',
    businessName: 'Green Loop', partnerType: 'Recycler', acceptedCategories: ['Electronics', 'Batteries'],
  });
  assert.equal(registration.status, 201);
  assert.equal(registration.body.data.user.role, 'partner');
  assert.equal(registration.body.data.user.partnerStatus, 'pending');
  assert.equal(registration.body.data.user.businessName, 'Green Loop');
  assert.deepEqual(registration.body.data.user.acceptedCategories, ['Electronics', 'Batteries']);
  const token = registration.body.data.token;
  const partner = await User.findOne({ email: 'new-partner@example.com' }).select('+passwordHash');
  assert.notEqual(partner.passwordHash, 'secure-pass-123');
  assert.equal((await request(app).get('/api/v1/partner/requests/eligible').set('Authorization', `Bearer ${token}`)).status, 403);
  assert.equal((await request(app).get('/api/v1/partner/profile').set('Authorization', `Bearer ${token}`)).status, 200);
  assert.equal((await request(app).patch('/api/v1/partner/profile').set('Authorization', `Bearer ${token}`).send({
    name: partner.name, phone: partner.phone, address: partner.address, city: partner.city, pinCode: partner.pinCode, serviceArea: partner.serviceArea, partnerAvailable: true, partnerStatus: 'approved',
  })).status, 400);
  const admin = await User.create({ name: 'Admin', email: 'partner-admin@example.com', passwordHash: 'hashed', role: 'admin' });
  const adminToken = jwt.sign({ sub: admin.id }, config.jwtSecret, { expiresIn: '1h' });
  assert.equal((await request(app).patch(`/api/v1/admin/partners/${partner.id}/status`).send({ status: 'approved' })).status, 401);
  assert.equal((await request(app).patch(`/api/v1/admin/partners/${partner.id}/status`).set('Authorization', `Bearer ${token}`).send({ status: 'approved' })).status, 403);
  const approved = await request(app).patch(`/api/v1/admin/partners/${partner.id}/status`).set('Authorization', `Bearer ${adminToken}`).send({ status: 'approved' });
  assert.equal(approved.status, 200);
  assert.equal(approved.body.data.partnerStatus, 'approved');
  const updatedProfile = await request(app).patch('/api/v1/partner/profile').set('Authorization', `Bearer ${token}`).send({
    name: partner.name, phone: partner.phone, address: partner.address, city: partner.city, pinCode: partner.pinCode,
    serviceArea: partner.serviceArea, businessName: 'Green Loop Central', partnerType: 'Recycler',
    acceptedCategories: ['Electronics', 'Batteries'], partnerAvailable: true,
  });
  assert.equal(updatedProfile.status, 200);
  assert.equal(updatedProfile.body.data.businessName, 'Green Loop Central');
  assert.equal(updatedProfile.body.data.partnerStatus, 'approved');
  assert.equal((await request(app).patch('/api/v1/partner/profile').set('Authorization', `Bearer ${token}`).send({
    name: partner.name, phone: partner.phone, address: partner.address, city: partner.city, pinCode: partner.pinCode,
    serviceArea: partner.serviceArea, partnerAvailable: true, partnerStatus: 'rejected',
  })).status, 400);
  assert.equal((await request(app).get('/api/v1/partner/requests/eligible').set('Authorization', `Bearer ${token}`)).status, 200);
  assert.equal(await PartnerApprovalAudit.countDocuments({ partner: partner.id, to: 'approved' }), 1);
});

test('rejected and suspended partners are blocked and admin approval writes are protected', async () => {
  const admin = await User.create({ name: 'Admin', email: 'partner-admin-two@example.com', passwordHash: 'hashed', role: 'admin' });
  const adminToken = jwt.sign({ sub: admin.id }, config.jwtSecret, { expiresIn: '1h' });
  for (const status of ['rejected', 'suspended']) {
    const partner = await User.create({ name: status, email: `${status}@example.com`, passwordHash: 'hashed', role: 'partner', partnerStatus: status });
    const token = jwt.sign({ sub: partner.id }, config.jwtSecret, { expiresIn: '1h' });
    assert.equal((await request(app).get('/api/v1/partner/requests/mine').set('Authorization', `Bearer ${token}`)).status, 403);
    assert.equal((await request(app).get(`/api/v1/admin/partners?status=${status}`).set('Authorization', `Bearer ${adminToken}`)).body.data.length, 1);
  }
  const customer = await User.create({ name: 'Customer', email: 'nonadmin@example.com', passwordHash: 'hashed', role: 'customer' });
  const customerToken = jwt.sign({ sub: customer.id }, config.jwtSecret, { expiresIn: '1h' });
  assert.equal((await request(app).get('/api/v1/admin/partners').set('Authorization', `Bearer ${customerToken}`)).status, 403);
});

test('partner declines are private to that partner and availability controls eligibility', async () => {
  const customer = await register('Request Owner', 'owner@example.com');
  const partnerA = await User.create({ name: 'Partner A', email: 'a@example.com', passwordHash: 'hashed', role: 'partner', partnerStatus: 'approved', phone: '+911111111111', address: '1 Main Street', city: 'Delhi', pinCode: '110001', serviceArea: 'North Delhi' });
  const partnerB = await User.create({ name: 'Partner B', email: 'b@example.com', passwordHash: 'hashed', role: 'partner', partnerStatus: 'approved', phone: '+922222222222' });
  const tokenA = jwt.sign({ sub: partnerA.id }, config.jwtSecret, { expiresIn: '1h' });
  const tokenB = jwt.sign({ sub: partnerB.id }, config.jwtSecret, { expiresIn: '1h' });
  const created = await request(app).post('/api/v1/requests').set('Authorization', `Bearer ${customer}`).send({ item: { category: 'E-Waste', name: 'Laptop', condition: 'Used' }, pickup: { address: '12 Green Street', contactName: 'Owner', contactPhone: '+919999999999' } });
  const id = created.body.data._id;
  const profileBody = { name: partnerA.name, phone: partnerA.phone, address: partnerA.address, city: partnerA.city, pinCode: partnerA.pinCode, serviceArea: partnerA.serviceArea, partnerAvailable: false };
  assert.equal((await request(app).patch('/api/v1/partner/profile').set('Authorization', `Bearer ${tokenA}`).send(profileBody)).body.data.partnerAvailable, false);
  assert.deepEqual((await request(app).get('/api/v1/partner/requests/eligible').set('Authorization', `Bearer ${tokenA}`)).body.data, []);
  assert.equal((await request(app).post(`/api/v1/partner/requests/${id}/accept`).set('Authorization', `Bearer ${tokenA}`).send({})).status, 409);
  assert.equal((await request(app).patch('/api/v1/partner/profile').set('Authorization', `Bearer ${tokenA}`).send({ ...profileBody, partnerAvailable: true })).status, 200);
  assert.equal((await request(app).post(`/api/v1/partner/requests/${id}/reject`).set('Authorization', `Bearer ${tokenA}`).send({ reason: 'Outside my service area' })).status, 200);
  assert.deepEqual((await request(app).get('/api/v1/partner/requests/eligible').set('Authorization', `Bearer ${tokenA}`)).body.data, []);
  assert.equal((await request(app).get('/api/v1/partner/requests/eligible').set('Authorization', `Bearer ${tokenB}`)).body.data.length, 1);
  assert.equal((await request(app).post(`/api/v1/partner/requests/${id}/accept`).set('Authorization', `Bearer ${tokenB}`)).status, 200);
  const ownerRequests = await request(app).get('/api/v1/requests/mine').set('Authorization', `Bearer ${customer}`);
  assert.equal(ownerRequests.body.data[0].partner.phone, partnerB.phone);
  const other = await register('Other owner', 'other-owner@example.com');
  assert.equal((await request(app).get(`/api/v1/requests/${id}`).set('Authorization', `Bearer ${other}`)).status, 403);
});

test('customer can route a pickup to a selected available partner', async () => {
  const customer = await register('Map Customer', 'map-route@example.com');
  const partnerA = await User.create({
    name: 'Selected Partner',
    email: 'selected-partner@example.com',
    passwordHash: 'hashed',
    role: 'partner',
    partnerStatus: 'approved',
    partnerAvailable: true,
  });
  const partnerB = await User.create({
    name: 'Other Partner',
    email: 'other-partner@example.com',
    passwordHash: 'hashed',
    role: 'partner',
    partnerStatus: 'approved',
    partnerAvailable: true,
  });
  const tokenA = jwt.sign({ sub: partnerA.id }, config.jwtSecret, { expiresIn: '1h' });
  const tokenB = jwt.sign({ sub: partnerB.id }, config.jwtSecret, { expiresIn: '1h' });

  const created = await request(app)
    .post('/api/v1/requests')
    .set('Authorization', `Bearer ${customer}`)
    .send({
      item: { category: 'E-Waste', name: 'Old Laptop', condition: 'Used', quantity: 1 },
      pickup: {
        address: '12 Green Street',
        contactName: 'Map Customer',
        contactPhone: '+919999999999',
        preferredPartnerId: partnerA.id,
      },
    });

  assert.equal(created.status, 201);
  assert.equal(created.body.data.preferredPartner.toString(), partnerA.id.toString());
  const assignedInbox = await request(app).get('/api/v1/notifications').set('Authorization', `Bearer ${tokenA}`);
  assert.equal(assignedInbox.body.data.items[0].type, 'pickup_assigned');
  assert.equal(assignedInbox.body.data.items[0].relatedPickupId, created.body.data._id);
  const unselectedInbox = await request(app).get('/api/v1/notifications').set('Authorization', `Bearer ${tokenB}`);
  assert.equal(unselectedInbox.body.data.items.length, 0);
  assert.equal((await request(app).post(`/api/v1/partner/requests/${created.body.data._id}/accept`).set('Authorization', `Bearer ${tokenB}`).send({})).status, 409);

  const eligibleA = await request(app)
    .get('/api/v1/partner/requests/eligible')
    .set('Authorization', `Bearer ${tokenA}`);
  assert.equal(eligibleA.status, 200);
  assert.equal(eligibleA.body.data.length, 1);

  const eligibleB = await request(app)
    .get('/api/v1/partner/requests/eligible')
    .set('Authorization', `Bearer ${tokenB}`);
  assert.equal(eligibleB.status, 200);
  assert.equal(eligibleB.body.data.length, 0);

  const accepted = await request(app)
    .post(`/api/v1/partner/requests/${created.body.data._id}/accept`)
    .set('Authorization', `Bearer ${tokenA}`);
  assert.equal(accepted.status, 200);
  assert.equal(accepted.body.data.partner.toString(), partnerA.id.toString());
});

test('declined preferred pickup notifies customer and other eligible partners', async () => {
  const customerToken = await register('Release Customer', 'release-customer@example.com');
  const declinedPartner = await register('Declined Partner', 'declined-partner@example.com', 'partner');
  const otherPartner = await register('Available Partner', 'available-partner@example.com', 'partner');
  const otherPartnerUser = await User.findOne({ email: 'available-partner@example.com' });
  const created = await request(app).post('/api/v1/requests').set('Authorization', `Bearer ${customerToken}`).send({
    item: { category: 'E-Waste', name: 'Tablet', condition: 'Used' },
    pickup: { address: '12 Green Street', contactName: 'Owner', contactPhone: '+919999999999', preferredPartnerId: (await User.findOne({ email: 'declined-partner@example.com' })).id },
  });
  const pickupId = created.body.data._id;
  assert.equal(created.status, 201);

  const declined = await request(app).post(`/api/v1/partner/requests/${pickupId}/reject`).set('Authorization', `Bearer ${declinedPartner}`).send({ reason: 'Unavailable today' });
  assert.equal(declined.status, 200);
  const customerInbox = await request(app).get('/api/v1/notifications').set('Authorization', `Bearer ${customerToken}`);
  assert.equal(customerInbox.body.data.items[0].type, 'pickup_released');
  assert.match(customerInbox.body.data.items[0].message, /available for another partner/);
  const remainingPartnerInbox = await request(app).get('/api/v1/notifications').set('Authorization', `Bearer ${otherPartner}`);
  assert.equal(remainingPartnerInbox.body.data.items[0].type, 'pickup_released');
  assert.equal(remainingPartnerInbox.body.data.items[0].relatedPickupId, pickupId);
  assert.equal(await Notification.countDocuments({ userId: otherPartnerUser.id, relatedPickupId: pickupId, type: 'pickup_released' }), 1);
});

test('admin dashboard, customer directory, and pickup monitor are authorized and data-backed', async () => {
  const admin = await User.create({ name: 'Platform Admin', email: 'platform-admin@example.com', passwordHash: 'hashed', role: 'admin' });
  const adminToken = jwt.sign({ sub: admin.id, role: 'customer' }, config.jwtSecret, { expiresIn: '1h' });
  const customer = await User.create({ name: 'Directory Customer', email: 'directory@example.com', passwordHash: 'hashed', role: 'customer' });
  const customerToken = jwt.sign({ sub: customer.id }, config.jwtSecret, { expiresIn: '1h' });
  const partner = await User.create({ name: 'Unapproved Partner', email: 'not-admin@example.com', passwordHash: 'hashed', role: 'partner', partnerStatus: 'approved' });
  const partnerToken = jwt.sign({ sub: partner.id }, config.jwtSecret, { expiresIn: '1h' });
  await User.create({ name: 'Pending', email: 'pending-partner@example.com', passwordHash: 'hashed', role: 'partner', partnerStatus: 'pending' });
  await User.create({ name: 'Approved', email: 'approved-partner@example.com', passwordHash: 'hashed', role: 'partner', partnerStatus: 'approved' });
  await User.create({ name: 'Rejected', email: 'rejected-partner@example.com', passwordHash: 'hashed', role: 'partner', partnerStatus: 'rejected' });
  await PickupRequest.create({
    customer: customer.id,
    item: { category: 'Electronics', name: 'Laptop', condition: 'Used', quantity: 1 },
    pickup: { address: '12 Green Street', contactName: 'Directory Customer', contactPhone: '+911234567890' },
    status: 'Completed', history: [],
  });
  await PickupRequest.create({
    customer: customer.id,
    item: { category: 'Electronics', name: 'Tablet', condition: 'Used', quantity: 1 },
    pickup: { address: '12 Green Street', contactName: 'Directory Customer', contactPhone: '+911234567890' },
    status: 'Submitted', history: [],
  });

  for (const path of ['/admin/dashboard/stats', '/admin/customers', '/admin/pickups']) {
    assert.equal((await request(app).get(`/api/v1${path}`)).status, 401);
    assert.equal((await request(app).get(`/api/v1${path}`).set('Authorization', `Bearer ${customerToken}`)).status, 403);
    assert.equal((await request(app).get(`/api/v1${path}`).set('Authorization', `Bearer ${partnerToken}`)).status, 403);
  }

  const stats = await request(app).get('/api/v1/admin/dashboard/stats').set('Authorization', `Bearer ${adminToken}`);
  assert.equal(stats.status, 200);
  assert.deepEqual(stats.body.data, {
    customers: 1, partners: 4, pendingPartners: 1, approvedPartners: 2,
    rejectedPartners: 1, pickups: 2, completedPickups: 1,
  });

  const customers = await request(app).get('/api/v1/admin/customers?search=directory').set('Authorization', `Bearer ${adminToken}`);
  assert.equal(customers.status, 200);
  assert.equal(customers.body.data.pagination.total, 1);
  assert.equal(customers.body.data.items[0].email, customer.email);
  assert.equal('passwordHash' in customers.body.data.items[0], false);

  const pickups = await request(app).get('/api/v1/admin/pickups?search=lap').set('Authorization', `Bearer ${adminToken}`);
  assert.equal(pickups.status, 200);
  assert.equal(pickups.body.data.pagination.total, 1);
  assert.equal(pickups.body.data.items[0].item.name, 'Laptop');
});

test('notifications are authenticated, private, and can be marked read by their owner', async () => {
  const ownerToken = await register('Owner', 'notification-owner@example.com');
  const otherToken = await register('Other', 'notification-other@example.com');
  const owner = await User.findOne({ email: 'notification-owner@example.com' });
  const other = await User.findOne({ email: 'notification-other@example.com' });
  const own = await Notification.create({
    userId: owner.id, type: 'pickup_accepted', title: 'Pickup accepted',
    message: 'A partner accepted your pickup.', eventKey: 'test:owner',
  });
  const theirs = await Notification.create({
    userId: other.id, type: 'pickup_completed', title: 'Pickup complete',
    message: 'The pickup process is complete.', eventKey: 'test:other',
  });

  assert.equal((await request(app).get('/api/v1/notifications')).status, 401);
  const ownList = await request(app).get('/api/v1/notifications').set('Authorization', `Bearer ${ownerToken}`);
  assert.equal(ownList.status, 200);
  assert.equal(ownList.body.data.items.length, 1);
  assert.equal(ownList.body.data.items[0].id, own.id);
  assert.equal(ownList.body.data.unreadCount, 1);
  assert.equal((await request(app).get('/api/v1/notifications').set('Authorization', `Bearer ${otherToken}`)).body.data.items[0].id, theirs.id);
  assert.equal((await request(app).patch(`/api/v1/notifications/${own.id}/read`)).status, 401);
  assert.equal((await request(app).patch(`/api/v1/notifications/${theirs.id}/read`).set('Authorization', `Bearer ${ownerToken}`)).status, 404);
  assert.equal((await Notification.findById(theirs.id)).isRead, false);

  const marked = await request(app).patch(`/api/v1/notifications/${own.id}/read`).set('Authorization', `Bearer ${ownerToken}`);
  assert.equal(marked.status, 200);
  assert.equal(marked.body.data.isRead, true);
  assert.equal((await Notification.findById(own.id)).isRead, true);
  await Notification.create({ userId: owner.id, type: 'pickup_available', title: 'Available', message: 'A pickup is available.', eventKey: 'test:owner-two' });
  const allRead = await request(app).patch('/api/v1/notifications/read-all').set('Authorization', `Bearer ${ownerToken}`);
  assert.equal(allRead.status, 200);
  assert.equal(allRead.body.data.modifiedCount, 1);
});

test('customer submission is shared with partner, single claim wins, and transitions are validated', async () => {
  const customer = await register('Riya', 'riya@example.com');
  const partner = await register('Partner One', 'partner@example.com', 'partner');
  const otherPartner = await register('Partner Two', 'partner2@example.com', 'partner');
  assert.equal((await request(app).get('/api/v1/requests/not-an-id').set('Authorization', `Bearer ${customer}`)).status, 400);
  const submitted = await request(app).post('/api/v1/requests').set('Authorization', `Bearer ${customer}`).send({
    item: { category: 'E-Waste', name: 'Old laptop', condition: 'Not working', quantity: 1 },
    pickup: { address: '12 Green Street', contactName: 'Riya', contactPhone: '+911234567890' },
  });
  assert.equal(submitted.status, 201);
  const id = submitted.body.data._id;
  assert.equal(Object.hasOwn(submitted.body.data, 'passwordHash'), false);
  assert.equal((await request(app).get('/api/v1/requests/mine').set('Authorization', `Bearer ${partner}`)).status, 403);
  const availableResponse = await request(app).get('/api/v1/partner/requests/eligible').set('Authorization', `Bearer ${partner}`);
  assert.equal(availableResponse.body.data.length, 1);
  const partnerInbox = await request(app).get('/api/v1/notifications').set('Authorization', `Bearer ${partner}`);
  assert.equal(partnerInbox.body.data.items[0].type, 'pickup_available');
  assert.equal(partnerInbox.body.data.items[0].relatedPickupId, id);
  const otherPartnerInbox = await request(app).get('/api/v1/notifications').set('Authorization', `Bearer ${otherPartner}`);
  assert.equal(otherPartnerInbox.body.data.items[0].type, 'pickup_available');
  assert.equal(Object.hasOwn(availableResponse.body.data[0].pickup, 'address'), false);
  assert.equal(Object.hasOwn(availableResponse.body.data[0].pickup, 'contactPhone'), false);
  const claims = await Promise.all([
    request(app).post(`/api/v1/partner/requests/${id}/accept`).set('Authorization', `Bearer ${partner}`),
    request(app).post(`/api/v1/partner/requests/${id}/accept`).set('Authorization', `Bearer ${otherPartner}`),
  ]);
  assert.deepEqual(claims.map((claim) => claim.status).sort(), [200, 409]);
  const winner = claims.find((claim) => claim.status === 200);
  assert.ok(winner.body.data.pickup.address);
  const wonToken = winner.body.data.partner.toString() === (await User.findOne({ email: 'partner@example.com' })).id ? partner : otherPartner;
  const assignedAfterAccept = await request(app).get('/api/v1/partner/requests/mine').set('Authorization', `Bearer ${wonToken}`);
  assert.equal(assignedAfterAccept.status, 200);
  assert.equal(assignedAfterAccept.body.data.length, 1);
  assert.equal(assignedAfterAccept.body.data[0].status, 'Accepted');
  assert.ok(assignedAfterAccept.body.data[0].partner.name);
  assert.deepEqual((await request(app).get('/api/v1/partner/requests/eligible').set('Authorization', `Bearer ${wonToken}`)).body.data, []);
  const customerInboxAfterAccept = await request(app).get('/api/v1/notifications').set('Authorization', `Bearer ${customer}`);
  assert.equal(customerInboxAfterAccept.body.data.items[0].type, 'pickup_accepted');
  const invalid = await request(app).patch(`/api/v1/partner/requests/${id}/status`).set('Authorization', `Bearer ${wonToken}`).send({ status: 'Completed' });
  assert.equal(invalid.status, 409);
  const collected = await request(app).patch(`/api/v1/partner/requests/${id}/status`).set('Authorization', `Bearer ${wonToken}`).send({ status: 'Collected', note: 'Collected safely' });
  assert.equal(collected.status, 200);
  assert.deepEqual((await request(app).get('/api/v1/partner/requests/mine').set('Authorization', `Bearer ${wonToken}`)).body.data.map((entry) => entry.status), ['Collected']);
  assert.equal((await request(app).patch(`/api/v1/partner/requests/${id}/status`).set('Authorization', `Bearer ${wonToken}`).send({ status: 'Collected' })).status, 409);
  const customerId = (await User.findOne({ email: 'riya@example.com' })).id;
  assert.equal(await Notification.countDocuments({ userId: customerId, relatedPickupId: id, type: 'pickup_collected' }), 1);
  const wrongPartnerUpdate = await request(app).patch(`/api/v1/partner/requests/${id}/status`).set('Authorization', `Bearer ${otherPartner === wonToken ? partner : otherPartner}`).send({ status: 'ReceivedForProcessing' });
  assert.equal(wrongPartnerUpdate.status, 404);
  const customerView = await request(app).get(`/api/v1/requests/${id}`).set('Authorization', `Bearer ${customer}`);
  assert.equal(customerView.body.data.status, 'Collected');
  assert.equal(customerView.body.data.history.at(-1).note, 'Collected safely');
  const otherCustomer = await register('Asha', 'asha@example.com');
  const forbiddenCustomerRead = await request(app).get(`/api/v1/requests/${id}`).set('Authorization', `Bearer ${otherCustomer}`);
  assert.equal(forbiddenCustomerRead.status, 403);
  const forbidden = await request(app).get(`/api/v1/requests/${id}`).set('Authorization', `Bearer ${otherPartner === wonToken ? partner : otherPartner}`);
  assert.equal(forbidden.status, 403);
  const delivered = await request(app).patch(`/api/v1/partner/requests/${id}/status`).set('Authorization', `Bearer ${wonToken}`).send({ status: 'ReceivedForProcessing' });
  assert.equal(delivered.status, 200);
  const customerProcessing = await request(app).get(`/api/v1/requests/${id}`).set('Authorization', `Bearer ${customer}`);
  assert.equal(customerProcessing.body.data.status, 'ReceivedForProcessing');
  const processingComplete = await request(app).patch(`/api/v1/partner/requests/${id}/status`).set('Authorization', `Bearer ${wonToken}`).send({ status: 'Completed' });
  assert.equal(processingComplete.status, 200);
  const completedMine = await request(app).get('/api/v1/partner/requests/mine').set('Authorization', `Bearer ${wonToken}`);
  assert.deepEqual(completedMine.body.data.map((entry) => entry.status), ['Completed']);
  assert.equal(completedMine.body.data.filter((entry) => entry.status === 'Completed').length, 1);
  assert.equal((await request(app).get(`/api/v1/requests/${id}`).set('Authorization', `Bearer ${customer}`)).body.data.status, 'Completed');
  assert.deepEqual(processingComplete.body.data.history.map((event) => event.to), ['Submitted', 'Accepted', 'Collected', 'ReceivedForProcessing', 'Completed']);
  assert.equal(processingComplete.body.data.history.at(-1).actor.toString(), processingComplete.body.data.partner.toString());
  assert.equal(await Notification.countDocuments({ userId: customerId, relatedPickupId: id }), 4);
});

test('customers can cancel only their own eligible pickups and cancellation notices are idempotent', async () => {
  const customer = await register('Cancel Customer', 'cancel-customer@example.com');
  const otherCustomer = await register('Other Customer', 'cancel-other@example.com');
  const partner = await register('Cancel Partner', 'cancel-partner@example.com', 'partner');
  const partnerUser = await User.findOne({ email: 'cancel-partner@example.com' });
  const customerUser = await User.findOne({ email: 'cancel-customer@example.com' });
  const createPickup = (customerId, status = 'Submitted', partnerId = null) => PickupRequest.create({
    customer: customerId,
    item: { category: 'E-Waste', name: 'Laptop', condition: 'Used', quantity: 1 },
    pickup: { address: '12 Green Street', contactName: 'Customer', contactPhone: '1234567890' },
    partner: partnerId,
    status,
    history: [{ from: null, to: 'Submitted', actor: customerId, note: '' },
      ...(partnerId ? [{ from: 'Submitted', to: 'Accepted', actor: partnerId, note: '' }] : [])],
  });

  assert.equal((await request(app).post('/api/v1/requests/000000000000000000000001/cancel').send({})).status, 401);
  assert.equal((await request(app).post('/api/v1/requests/not-an-id/cancel').set('Authorization', `Bearer ${customer}`).send({})).status, 400);

  const assigned = await createPickup(customerUser.id, 'Accepted', partnerUser.id);
  const partnerAttempt = await request(app).post(`/api/v1/requests/${assigned.id}/cancel`).set('Authorization', `Bearer ${partner}`).send({});
  assert.equal(partnerAttempt.status, 403);
  const otherAttempt = await request(app).post(`/api/v1/requests/${assigned.id}/cancel`).set('Authorization', `Bearer ${otherCustomer}`).send({});
  assert.equal(otherAttempt.status, 403);
  const missing = await request(app).post('/api/v1/requests/000000000000000000000001/cancel').set('Authorization', `Bearer ${customer}`).send({});
  assert.equal(missing.status, 404);

  const cancelled = await request(app).post(`/api/v1/requests/${assigned.id}/cancel`)
    .set('Authorization', `Bearer ${customer}`).send({ reason: 'Plans changed' });
  assert.equal(cancelled.status, 200);
  assert.equal(cancelled.body.data.status, 'Cancelled');
  assert.deepEqual(cancelled.body.data.history.map((entry) => entry.to), ['Submitted', 'Accepted', 'Cancelled']);
  assert.equal(cancelled.body.data.history.at(-1).from, 'Accepted');
  assert.equal(cancelled.body.data.history.at(-1).note, 'Plans changed');
  assert.equal(await Notification.countDocuments({ userId: customerUser.id, relatedPickupId: assigned.id, type: 'pickup_cancelled' }), 1);
  assert.equal(await Notification.countDocuments({ userId: partnerUser.id, relatedPickupId: assigned.id, type: 'pickup_cancelled' }), 1);
  const repeated = await request(app).post(`/api/v1/requests/${assigned.id}/cancel`).set('Authorization', `Bearer ${customer}`).send({});
  assert.equal(repeated.status, 409);
  assert.equal(await Notification.countDocuments({ relatedPickupId: assigned.id, type: 'pickup_cancelled' }), 2);
  assert.equal((await request(app).get('/api/v1/partner/requests/mine').set('Authorization', `Bearer ${partner}`)).body.data.length, 0);

  const unassigned = await createPickup(customerUser.id);
  assert.equal((await request(app).post(`/api/v1/requests/${unassigned.id}/cancel`).set('Authorization', `Bearer ${customer}`).send({})).status, 200);
  assert.equal(await Notification.countDocuments({ userId: partnerUser.id, relatedPickupId: unassigned.id, type: 'pickup_cancelled' }), 0);

  for (const status of ['Collected', 'ReceivedForProcessing', 'Completed', 'Cancelled']) {
    const ineligible = await createPickup(customerUser.id, status);
    const response = await request(app).post(`/api/v1/requests/${ineligible.id}/cancel`).set('Authorization', `Bearer ${customer}`).send({});
    assert.equal(response.status, 409, `${status} should not be cancellable`);
    assert.equal(await Notification.countDocuments({ relatedPickupId: ineligible.id, type: 'pickup_cancelled' }), 0);
  }
  const oversized = await request(app).post(`/api/v1/requests/${(await createPickup(customerUser.id)).id}/cancel`)
    .set('Authorization', `Bearer ${customer}`).send({ reason: 'x'.repeat(301) });
  assert.equal(oversized.status, 400);
});
