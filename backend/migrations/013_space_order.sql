CREATE TABLE IF NOT EXISTS space_order (
 user_id TEXT NOT NULL, space_id TEXT NOT NULL, position INTEGER NOT NULL CHECK(position>=0),
 PRIMARY KEY(user_id,space_id),
 FOREIGN KEY(space_id,user_id) REFERENCES space_members(space_id,user_id) ON DELETE CASCADE
);
