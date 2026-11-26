CREATE TABLE IF NOT EXISTS account_emails (
 email TEXT NOT NULL PRIMARY KEY COLLATE NOCASE,
 user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
 verified_at INTEGER NOT NULL CHECK(verified_at>0)
);
CREATE INDEX IF NOT EXISTS account_emails_user ON account_emails(user_id,verified_at,email);
CREATE TABLE IF NOT EXISTS account_email_challenges (
 id TEXT PRIMARY KEY, user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
 email TEXT NOT NULL COLLATE NOCASE, token_hash TEXT NOT NULL UNIQUE,
 created_at INTEGER NOT NULL DEFAULT(unixepoch()), expires_at INTEGER NOT NULL, used_at INTEGER
);
CREATE INDEX IF NOT EXISTS account_email_challenges_email ON account_email_challenges(email,created_at);
CREATE INDEX IF NOT EXISTS account_email_challenges_user ON account_email_challenges(user_id);
CREATE TRIGGER IF NOT EXISTS account_profiles_record_email
AFTER INSERT ON account_profiles WHEN NEW.verified_at>0 BEGIN
 INSERT INTO account_emails(email,user_id,verified_at) VALUES(NEW.email,NEW.user_id,NEW.verified_at)
 ON CONFLICT(email) DO NOTHING;
 SELECT RAISE(ABORT,'Account email is already linked')
 WHERE NOT EXISTS(SELECT 1 FROM account_emails WHERE email=NEW.email AND user_id=NEW.user_id);
END;
INSERT INTO account_emails(email,user_id,verified_at)
 SELECT email,user_id,verified_at FROM account_profiles WHERE verified_at>0 ON CONFLICT(email) DO NOTHING;
