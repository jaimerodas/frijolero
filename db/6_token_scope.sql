-- What a token opens. 'upload' is /api/upload, for the iOS Shortcut. 'read' is /api/mcp, where
-- Claude reads the ledger. Every token of before this version uploads.
ALTER TABLE api_tokens ADD COLUMN scope TEXT NOT NULL DEFAULT 'upload';
