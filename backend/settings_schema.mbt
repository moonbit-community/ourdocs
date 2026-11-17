///|
let settings_schema : String =
  #|CREATE TABLE IF NOT EXISTS user_settings (
  #| user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  #| language TEXT NOT NULL DEFAULT 'en', timezone TEXT NOT NULL DEFAULT 'system',
  #| appearance TEXT NOT NULL DEFAULT 'system', bio TEXT NOT NULL DEFAULT ''
  #|);
  #|CREATE TABLE IF NOT EXISTS user_avatars (
  #| user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  #| version TEXT NOT NULL, content BLOB NOT NULL
  #|);
  #|CREATE TABLE IF NOT EXISTS space_settings (
  #| space_id TEXT PRIMARY KEY REFERENCES spaces(id) ON DELETE CASCADE,
  #| icon TEXT NOT NULL DEFAULT '', color TEXT NOT NULL DEFAULT 'auto'
  #|);
