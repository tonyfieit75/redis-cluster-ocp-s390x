const express = require('express');
const Redis = require('ioredis');
const faker = require('faker');

const app = express();
const PORT = process.env.PORT ? Number(process.env.PORT) : 3000;
const REDIS_PASSWORD = process.env.REDIS_PASSWORD;
const PREFIX = 'user:';

// ----- Express setup -----
app.use(express.urlencoded({ extended: true }));
app.set('view engine', 'ejs');

// Cheap health check (no Redis)
app.get('/healthz', (_req, res) => res.status(200).send('ok'));

// ----- Redis Cluster (seed only pods that actually exist) -----
const redis = new Redis.Cluster(
  [
    { host: 'redis-cluster-leader-0.redis-cluster-leader-headless.z-redis-operator.svc', port: 6379 },
    { host: 'redis-cluster-follower-0.redis-cluster-follower-headless.z-redis-operator.svc', port: 6379 },
    { host: 'redis-cluster-follower-1.redis-cluster-follower-headless.z-redis-operator.svc', port: 6379 },
  ],
  {
    redisOptions: {
      password: REDIS_PASSWORD,
      connectTimeout: 5000,
      maxRetriesPerRequest: 2,
      enableReadyCheck: true,
      // enableOfflineQueue: false, // uncomment if you prefer failing fast when disconnected
    },
  }
);

// Optional: basic connection logs
redis.on('connect', () => console.log('[redis] connect'));
redis.on('ready', () => console.log('[redis] ready'));
redis.on('error', (e) => console.error('[redis] error:', e.message));
redis.on('end', () => console.warn('[redis] connection closed'));

// ----- Helpers -----
async function scanKeys(prefix) {
  const keys = [];
  let cursor = '0';
  do {
    const [next, batch] = await redis.scan(cursor, 'MATCH', `${prefix}*`, 'COUNT', 100);
    cursor = next;
    keys.push(...batch);
  } while (cursor !== '0');
  return keys;
}

// ----- Routes -----
// Seed 20 synthetic records
app.get('/seed', async (_req, res) => {
  try {
    for (let i = 1; i <= 20; i++) {
      const user = {
        id: i,
        name: faker.name.findName(),
        email: faker.internet.email(),
        city: faker.address.city(),
      };
      await redis.hset(PREFIX + i, user);
    }
    res.redirect('/');
  } catch (e) {
    console.error('Seed error:', e);
    res.status(500).send('Seed error');
  }
});

// Home - show all records (SCAN, not KEYS)
app.get('/', async (_req, res) => {
  try {
    const keys = await scanKeys(PREFIX);
    const records = await Promise.all(keys.map((k) => redis.hgetall(k)));
    res.render('index', { records });
  } catch (e) {
    console.error('Read error:', e);
    res.status(500).send('Redis error');
  }
});

// Create
app.post('/create', async (req, res) => {
  try {
    const { id, name, email, city } = req.body;
    await redis.hset(PREFIX + id, { id, name, email, city });
    res.redirect('/');
  } catch (e) {
    console.error('Create error:', e);
    res.status(500).send('Create error');
  }
});

// Update
app.post('/update/:id', async (req, res) => {
  try {
    const { name, email, city } = req.body;
    await redis.hset(PREFIX + req.params.id, { id: req.params.id, name, email, city });
    res.redirect('/');
  } catch (e) {
    console.error('Update error:', e);
    res.status(500).send('Update error');
  }
});

// Delete
app.post('/delete/:id', async (req, res) => {
  try {
    await redis.del(PREFIX + req.params.id);
    res.redirect('/');
  } catch (e) {
    console.error('Delete error:', e);
    res.status(500).send('Delete error');
  }
});

// ----- Start server -----
app.listen(PORT, '0.0.0.0', () => {
  console.log(`Redis CRUD app running at http://0.0.0.0:${PORT}`);
});

// Graceful shutdown
process.on('SIGTERM', async () => {
  console.log('SIGTERM received, closing...');
  try { await redis.quit(); } catch {}
  process.exit(0);
});
process.on('SIGINT', async () => {
  console.log('SIGINT received, closing...');
  try { await redis.quit(); } catch {}
  process.exit(0);
});

