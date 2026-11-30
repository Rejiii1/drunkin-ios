// No NAS on a phone: the database is saved by the app and synced through iCloud.
export const status = { enabled: false, dir: '', intervalMin: 0, last: null, error: '' };
export const listBackups = () => [];
export const runBackup = async () => {};
export const startBackups = () => {};
