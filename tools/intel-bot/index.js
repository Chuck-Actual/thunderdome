const fs = require("fs");
const path = require("path");
const { Client, Events, GatewayIntentBits } = require("discord.js");

const COOLDOWN_MS = 180000;
const WAIT = "Wait before the next grid.";

function loadEnvFile() {
  const file = path.join(__dirname, ".env");
  let text;
  try {
    text = fs.readFileSync(file, "utf8");
  } catch {
    return;
  }
  for (const line of text.split(/\n/)) {
    const trimmed = line.trim();
    if (!trimmed || trimmed.startsWith("#")) continue;
    const eq = trimmed.indexOf("=");
    if (eq < 1) continue;
    const key = trimmed.slice(0, eq).trim();
    let value = trimmed.slice(eq + 1).trim();
    if ((value.startsWith('"') && value.endsWith('"')) || (value.startsWith("'") && value.endsWith("'"))) {
      value = value.slice(1, -1);
    }
    if (process.env[key] === undefined) process.env[key] = value;
  }
}

loadEnvFile();

const token = process.env.DISCORD_TOKEN;
const channelId = process.env.DISCORD_CHANNEL_ID;
const dir = process.env.THUNDERDOME_DIR;

if (!token || !channelId || !dir) {
  console.error("Set DISCORD_TOKEN, DISCORD_CHANNEL_ID, and THUNDERDOME_DIR.");
  process.exit(1);
}

const inboxPath = path.join(dir, "intel_inbox.jsonl");
const repliesPath = path.join(dir, "intel_replies.jsonl");
const lastAccepted = new Map();
let posted = 0;
let channel;

function lineCount(file) {
  try {
    return fs.readFileSync(file, "utf8").split(/\n/).filter((line) => line.trim() !== "").length;
  } catch {
    return 0;
  }
}

function appendInbox(message) {
  const row = {
    id: message.id,
    user: message.author.id,
    name: message.member && message.member.displayName ? message.member.displayName : message.author.username,
    text: message.content,
  };
  fs.appendFileSync(inboxPath, JSON.stringify(row) + "\n", "utf8");
}

async function flushReplies() {
  if (!channel) return;
  let text = "";
  try {
    text = fs.readFileSync(repliesPath, "utf8");
  } catch {
    return;
  }
  const lines = text.split(/\n/).filter((line) => line.trim() !== "");
  if (lines.length < posted) posted = 0;
  while (posted < lines.length) {
    const line = lines[posted];
    posted += 1;
    let row;
    try {
      row = JSON.parse(line);
    } catch {
      continue;
    }
    if (!row || typeof row.text !== "string" || row.text === "") continue;
    await channel.send(row.text);
  }
}

const client = new Client({
  intents: [
    GatewayIntentBits.Guilds,
    GatewayIntentBits.GuildMessages,
    GatewayIntentBits.MessageContent,
  ],
});

client.once(Events.ClientReady, async (ready) => {
  channel = await client.channels.fetch(channelId);
  posted = lineCount(repliesPath);
  const where = channel && channel.name ? "#" + channel.name : channelId;
  console.log(`Watching ${where} (${channelId}) as ${ready.user.tag}`);
  setInterval(() => {
    flushReplies().catch((err) => console.error("reply post failed:", err.message));
  }, 1000);
});

client.on(Events.MessageCreate, async (message) => {
  if (message.author.bot) return;
  if (!message.guildId) return;
  const text = message.content || "(empty)";
  console.log(`heard in ${message.channelId}: ${text}`);
  if (message.channelId !== channelId) {
    console.log(`ignored. This bot is watching ${channelId}.`);
    return;
  }
  const now = Date.now();
  const last = lastAccepted.get(message.author.id) || 0;
  if (now - last < COOLDOWN_MS) {
    await message.channel.send(WAIT);
    return;
  }
  lastAccepted.set(message.author.id, now);
  try {
    appendInbox(message);
    console.log("saved to inbox");
  } catch (err) {
    console.error("inbox write failed:", err.message);
  }
});

client.on(Events.Error, (err) => console.error("client error:", err.message));

client.login(token);
