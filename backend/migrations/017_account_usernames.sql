CREATE TABLE IF NOT EXISTS account_username_changes (
 user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE
);
