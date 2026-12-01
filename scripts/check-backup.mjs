import { createDecipheriv, createHash, pbkdf2Sync, timingSafeEqual } from 'node:crypto';
import { readFile, stat } from 'node:fs/promises';

const limit = 15 * 1024 * 1024;
const format = 'MoneyFlow/v1/AES-256-GCM/PBKDF2-SHA256/600000';
const file = process.argv[2];
if (!file) {
  console.error('Usage: node scripts/check-backup.mjs FILE');
  process.exit(2);
}
try {
  if ((await stat(file)).size > limit) throw new Error('Backup exceeds 15 MiB');
  const input = await readFile(file);
  if (input.length > limit) throw new Error('Backup exceeds 15 MiB');
  let wrapper = JSON.parse(input);
  const encrypted = Object.hasOwn(wrapper, 'ciphertext');
  if (encrypted) {
    if (wrapper.format !== format) throw new Error('Unsupported encryption format');
    const passphrase = process.env.MONEYFLOW_BACKUP_PASSPHRASE;
    if (!passphrase) throw new Error('Set MONEYFLOW_BACKUP_PASSPHRASE to verify an encrypted backup');
    const salt = Buffer.from(wrapper.salt, 'base64');
    const nonce = Buffer.from(wrapper.nonce, 'base64');
    const mac = Buffer.from(wrapper.mac, 'base64');
    if (salt.length !== 16 || nonce.length !== 12 || mac.length !== 16) {
      throw new Error('Invalid encryption fields');
    }
    const key = pbkdf2Sync(passphrase, salt, 600_000, 32, 'sha256');
    const decipher = createDecipheriv('aes-256-gcm', key, nonce, {authTagLength:16});
    decipher.setAAD(Buffer.from(format));
    decipher.setAuthTag(mac);
    wrapper = JSON.parse(Buffer.concat([decipher.update(Buffer.from(wrapper.ciphertext, 'base64')),decipher.final()]));
  }
  const payload = Buffer.from(wrapper.data, 'base64');
  const expected = Buffer.from(wrapper.sha256, 'base64');
  const actual = createHash('sha256').update(payload).digest();
  if (expected.length !== actual.length || !timingSafeEqual(expected, actual)) throw new Error('Checksum mismatch');
  const data = JSON.parse(payload);
  if (data.version !== 1 || !Array.isArray(data.events)) throw new Error('Unsupported backup schema');
  console.log(JSON.stringify({version:data.version, encrypted, events:data.events.length, checksum:'verified'}));
} catch (error) {
  const known = new Set(['Backup exceeds 15 MiB','Unsupported encryption format',
    'Set MONEYFLOW_BACKUP_PASSPHRASE to verify an encrypted backup','Invalid encryption fields',
    'Checksum mismatch','Unsupported backup schema']);
  console.error(known.has(error.message) ? error.message : 'Invalid backup, unreadable file or incorrect passphrase');
  process.exitCode = 1;
}
