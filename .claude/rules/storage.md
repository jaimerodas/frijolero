---
paths:
  - "lib/s3.rb"
  - "lib/local_pdfs.rb"
  - "lib/ledger_repo.rb"
  - "lib/db.rb"
  - "db/*.sql"
  - "config/known_hosts"
  - "test/s3_test.rb"
  - "test/local_pdfs_test.rb"
  - "test/ledger_repo_test.rb"
---

# The bucket, git and the database

- `S3` is a small SigV4 client over `Net::HTTP`. `uri_encode` is the only place that turns a space into `%20`. The tests replay two official AWS test vectors.
- `LocalPdfs` has the same five methods as `S3` (`put`, `get`, `list`, `presigned_url`, `delete_prefix`) on disk. `get` gives the bytes of one object, and both raise `S3::Error` when it is missing: the page of a tax document reads its XML with it (see `cfdi.md`). `put` sends a PDF unless the caller names another `content_type`: the XML of a tax document (see `cfdi.md`) is `application/xml`. On disk, the `/pdfs/*` route gives a file the type of its extension.
- `LedgerRepo` runs git as a subprocess (see "Git subprocesses"). `LedgerRepo.for(ledger)` uses the ledger's deploy key (`ledgers/<id>/deploy_key`) when the file exists. The key is the only credential that git gets. A ledger without one has no remote, so its commits stay local.
  - With a key, ssh runs with `IdentitiesOnly=yes`, `StrictHostKeyChecking=yes` and `config/known_hosts`. That file holds the published host keys of github.com and gitlab.com. When a host rotates a key, replace its lines.
  - `clone` and `add_remote` accept only `git@<host>:<path>` or `ssh://git@<host>/<path>`, with a host from `config/known_hosts`. This is the trust boundary. A local path or `file://` would clone the ledger of another user from the disk, and `ext::` or a leading `-` would run a command.
  - Every git call runs with `-c core.symlinks=false`, so no checkout or pull makes a symlink, in any ledger. The first ledger and a template ledger have no such line in their config. A symlink from the person's remote could otherwise point an editor's write at another ledger.
  - `clone` clones with `--no-checkout` and refuses a tree larger than 100 MB before it writes the files. A later pull has no size limit.
  - `commit_and_push` is `commit`, every change of the clone as one local commit, and then `sync`, a pull with rebase and a push. "Varios cambios" uses the two apart, and `discard` to put the clone back at its last commit (see `pending.md`).
  - `keygen` makes an ed25519 key with `ssh-keygen`, and refuses to replace a key.
- `DB` (`lib/db.rb`) is one SQLite connection behind a Monitor, which is reentrant, so a transaction can call `execute`. At boot, each `db/<n>_*.sql` above `PRAGMA user_version` runs in its own transaction. Money is an integer of millionths (micro-dollars in `usage`, millionths of the document's currency in `cfdis`), never a float.
