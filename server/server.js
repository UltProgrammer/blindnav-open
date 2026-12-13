'use strict';

const http = require('node:http');
const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');

const PORT = Number(process.env.PORT || 8080);
const HOST = process.env.HOST || '0.0.0.0';
const DATA_FILE = process.env.DATA_FILE || path.join(__dirname, 'data.json');
const VALID_COMMANDS = new Set(['CANCEL', 'SOS', 'LOC', 'STATUS']);

function hashSecret(salt, secret) {
  return crypto.scryptSync(String(secret), salt, 32).toString('hex');
}

function makeSeedState() {
  const demoCredentials = [
    { id: 'user-amina', account: 'amina', name: 'Amina Hassan', role: 'visually_impaired', status: 'Online', secret: '2468' },
    { id: 'user-youssef', account: 'youssef', name: 'Youssef Ali', role: 'visually_impaired', status: 'Walking', secret: '13579' },
    { id: 'guide-nour', account: 'nour', name: 'Nour Khaled', role: 'guide', status: 'Online', secret: 'NourDemo1!' },
    { id: 'guide-samir', account: 'samir', name: 'Samir Adel', role: 'guide', status: 'Online', secret: 'SamirDemo1!' }
  ];

  const users = demoCredentials.map((u) => {
    const salt = crypto.randomBytes(16).toString('hex');
    return {
      id: u.id,
      account: u.account,
      name: u.name,
      role: u.role,
      status: u.status,
      salt,
      secretHash: hashSecret(salt, u.secret)
    };
  });

  return {
    users,
    assignments: {
      'user-amina': ['guide-nour', 'guide-samir'],
      'user-youssef': ['guide-nour']
    },
    commands: [],
    messages: [],
    telemetry: {}
  };
}

function loadState() {
  try {
    if (fs.existsSync(DATA_FILE)) {
      const parsed = JSON.parse(fs.readFileSync(DATA_FILE, 'utf8'));
      if (parsed && Array.isArray(parsed.users)) {
        return {
          users: parsed.users,
          assignments: parsed.assignments || {},
          commands: Array.isArray(parsed.commands) ? parsed.commands : [],
          messages: Array.isArray(parsed.messages) ? parsed.messages : [],
          telemetry: parsed.telemetry || {}
        };
      }
    }
  } catch (err) {
    console.error('Failed to load state, seeding fresh state:', err.message);
  }
  const seed = makeSeedState();
  saveState(seed);
  return seed;
}

function saveState(state) {
  try {
    fs.mkdirSync(path.dirname(DATA_FILE), { recursive: true });
    fs.writeFileSync(DATA_FILE, JSON.stringify(state, null, 2), 'utf8');
  } catch (err) {
    console.error('Failed to persist state:', err.message);
  }
}

const state = loadState();

const sampleTelemetry = {
  lat: 30.0444,
  lon: 31.2357,
  nearest_cm: 74,
  battery: 86,
  fall: false,
  shout: false,
  sos: false,
  objects: [
    { label: 'Person', distance_cm: 74, direction: 'ahead', confidence: 0.94 },
    { label: 'Curb', distance_cm: 128, direction: 'right', confidence: 0.89 },
    { label: 'Bicycle', distance_cm: 310, direction: 'left', confidence: 0.81 }
  ]
};

function publicUser(u) {
  return { id: u.id, name: u.name, role: u.role, status: u.status || 'Online' };
}

function canCommunicate(userId, guideId) {
  const guides = state.assignments[userId];
  return Array.isArray(guides) && guides.includes(guideId);
}

function passwordProblem(value) {
  if (typeof value !== 'string' || value.length < 8) return 'Use at least 8 characters.';
  if (!/[0-9]/.test(value)) return 'Include at least one number.';
  if (!/[A-Z]/.test(value)) return 'Include at least one capital letter.';
  if (!/[a-z]/.test(value)) return 'Include at least one small letter.';
  if (!/[^A-Za-z0-9]/.test(value)) return 'Include at least one special character.';
  return null;
}

function sendJson(res, status, data) {
  const body = JSON.stringify(data);
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Allow-Methods': 'GET, POST, PUT, OPTIONS',
    'Access-Control-Allow-Headers': 'Content-Type, Authorization'
  });
  res.end(body);
}

function readBody(req) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let total = 0;
    req.on('data', (chunk) => {
      total += chunk.length;
      if (total > 1024 * 1024) {
        reject(new Error('Request body too large'));
        req.destroy();
        return;
      }
      chunks.push(chunk);
    });
    req.on('end', () => {
      if (chunks.length === 0) return resolve({});
      try {
        resolve(JSON.parse(Buffer.concat(chunks).toString('utf8')));
      } catch {
        reject(new Error('Invalid JSON body'));
      }
    });
    req.on('error', reject);
  });
}

const server = http.createServer(async (req, res) => {
  if (req.method === 'OPTIONS') {
    res.writeHead(204, {
      'Access-Control-Allow-Origin': '*',
      'Access-Control-Allow-Methods': 'GET, POST, PUT, OPTIONS',
      'Access-Control-Allow-Headers': 'Content-Type, Authorization'
    });
    return res.end();
  }

  const url = new URL(req.url, `http://${req.headers.host || 'localhost'}`);
  const pathname = url.pathname;

  try {
    if (req.method === 'GET' && pathname === '/health') {
      return sendJson(res, 200, { ok: true, service: 'blindnav-open-server', time: new Date().toISOString() });
    }

    if (req.method === 'GET' && pathname === '/users') {
      return sendJson(res, 200, { users: state.users.map(publicUser) });
    }

    if (req.method === 'POST' && pathname === '/auth/register') {
      const body = await readBody(req);
      const account = String(body.account || '').trim().toLowerCase();
      const name = String(body.name || '').trim();
      const secret = String(body.secret || '');
      const role = body.role === 'guide' ? 'guide' : 'visually_impaired';

      if (!/^[a-z0-9_.-]{3,32}$/.test(account)) {
        return sendJson(res, 400, { error: 'Account name must be 3–32 letters, numbers, dots, underscores or hyphens.' });
      }
      if (role === 'guide') {
        const issue = passwordProblem(secret);
        if (issue) return sendJson(res, 400, { error: issue });
      } else if (!/^\d{4,6}$/.test(secret)) {
        return sendJson(res, 400, { error: 'Create a 4 to 6 digit PIN.' });
      }
      if (state.users.some((u) => u.account === account)) {
        return sendJson(res, 409, { error: 'That account name is already registered.' });
      }

      const salt = crypto.randomBytes(16).toString('hex');
      const user = {
        id: `${role === 'guide' ? 'guide' : 'user'}-${crypto.randomUUID()}`,
        account,
        name: name || account,
        role,
        status: 'Online',
        salt,
        secretHash: hashSecret(salt, secret)
      };
      state.users.push(user);
      saveState(state);
      return sendJson(res, 201, { user: publicUser(user) });
    }

    if (req.method === 'POST' && pathname === '/auth/login') {
      const body = await readBody(req);
      const account = String(body.account || '').trim().toLowerCase();
      const secret = String(body.secret || '');
      const role = body.role === 'guide' ? 'guide' : 'visually_impaired';

      const user = state.users.find((u) => u.account === account && u.role === role);
      if (!user || hashSecret(user.salt, secret) !== user.secretHash) {
        return sendJson(res, 401, { error: 'Account, password or PIN was not recognized.' });
      }
      return sendJson(res, 200, { user: publicUser(user) });
    }

    if (req.method === 'GET' && pathname === '/assignments') {
      return sendJson(res, 200, { links: state.assignments });
    }

    const assignMatch = pathname.match(/^\/assignments\/([^/]+)$/);
    if (req.method === 'PUT' && assignMatch) {
      const userId = decodeURIComponent(assignMatch[1]);
      const body = await readBody(req);
      const guideIds = Array.isArray(body.guideIds) ? body.guideIds.map(String) : [];
      state.assignments[userId] = Array.from(new Set(guideIds));
      saveState(state);
      return sendJson(res, 200, { userId, guideIds: state.assignments[userId] });
    }

    const telMatch = pathname.match(/^\/telemetry\/([^/]+)$/);
    if (telMatch) {
      const userId = decodeURIComponent(telMatch[1]);
      if (req.method === 'GET') {
        return sendJson(res, 200, { telemetry: state.telemetry[userId] || sampleTelemetry });
      }
      if (req.method === 'POST') {
        const body = await readBody(req);
        state.telemetry[userId] = { ...sampleTelemetry, ...body, updated_at: new Date().toISOString() };
        saveState(state);
        return sendJson(res, 200, { telemetry: state.telemetry[userId] });
      }
    }

    if (req.method === 'GET' && pathname === '/commands') {
      const userId = url.searchParams.get('userId');
      const pendingOnly = url.searchParams.get('pending') === 'true';
      let list = state.commands;
      if (userId) list = list.filter((c) => c.userId === userId);
      if (pendingOnly) list = list.filter((c) => !c.handled);
      return sendJson(res, 200, { commands: list });
    }

    if (req.method === 'POST' && pathname === '/commands') {
      const body = await readBody(req);
      const userId = String(body.userId || '');
      const guideId = String(body.guideId || '');
      const senderId = String(body.senderId || '');
      const command = String(body.command || '').toUpperCase();

      if (!VALID_COMMANDS.has(command) || !canCommunicate(userId, guideId) || senderId !== guideId) {
        return sendJson(res, 403, { error: 'This guide is not assigned to the selected person.' });
      }

      const item = {
        id: crypto.randomUUID(),
        userId,
        guideId,
        senderId,
        command,
        at: new Date().toISOString(),
        handled: false,
        response: null
      };
      state.commands.push(item);
      if (state.commands.length > 200) state.commands = state.commands.slice(-200);
      saveState(state);
      return sendJson(res, 201, { command: item });
    }

    const cmdRespondMatch = pathname.match(/^\/commands\/([^/]+)\/respond$/);
    if (req.method === 'POST' && cmdRespondMatch) {
      const id = decodeURIComponent(cmdRespondMatch[1]);
      const body = await readBody(req);
      const cmd = state.commands.find((c) => c.id === id);
      if (!cmd) return sendJson(res, 404, { error: 'Command not found.' });
      cmd.handled = true;
      cmd.response = body.response != null ? String(body.response) : null;
      saveState(state);
      return sendJson(res, 200, { command: cmd });
    }

    if (req.method === 'GET' && pathname === '/messages') {
      const userId = url.searchParams.get('userId');
      const guideId = url.searchParams.get('guideId');
      let list = state.messages;
      if (userId) list = list.filter((m) => m.userId === userId);
      if (guideId) list = list.filter((m) => m.guideId === guideId);
      return sendJson(res, 200, { messages: list });
    }

    if (req.method === 'POST' && pathname === '/messages') {
      const body = await readBody(req);
      const userId = String(body.userId || '');
      const guideId = String(body.guideId || '');
      const senderId = String(body.senderId || '');
      const from = String(body.from || 'User');
      const text = String(body.text || '').trim();
      const urgent = body.urgent === true;

      if (!text) return sendJson(res, 400, { error: 'Message text is required.' });
      if (!canCommunicate(userId, guideId)) {
        return sendJson(res, 403, { error: 'This guide is not assigned to that person.' });
      }

      const msg = {
        id: crypto.randomUUID(),
        userId,
        guideId,
        senderId,
        from,
        text,
        urgent,
        at: new Date().toISOString()
      };
      state.messages.push(msg);
      if (state.messages.length > 500) state.messages = state.messages.slice(-500);
      saveState(state);
      return sendJson(res, 201, { message: msg });
    }

    return sendJson(res, 404, { error: 'Not found' });
  } catch (err) {
    return sendJson(res, 500, { error: err.message || 'Internal server error' });
  }
});

if (require.main === module) {
  server.listen(PORT, HOST, () => {
    console.log(`BlindNav Open server listening on http://${HOST}:${PORT}`);
  });
}

module.exports = { server, state, hashSecret };
