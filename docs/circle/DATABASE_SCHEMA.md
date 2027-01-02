# What is stored

## On the server

SQLite inside one Durable Object. `backend/src/database.ts` makes it and takes it from version to version.

| Table | Holds |
|---|---|
| `meta` | the id of this database, and the hash of the setup key that was used |
| `members` | who belongs to the Circle, who owns it, who has left |
| `sessions` | one row for each signed-in device, with the hash of its token |
| `invites` | hashes of codes that weren't used yet, and when they end |
| `records` | the latest version of everything that is shared |
| `processed_ops` | answers to operations of the last 30 days |

A record is `id, kind, author, root, rev, seq, at, deleted, audience, opens_on, body`. `root` is the comment a
conversation started with. `body` is JSON that was checked before it was saved. A deleted record loses its words and
stays as a marker, so phones that were offline hear of it.

| Kind | Id | Changed by |
|---|---|---|
| `member` | the member's id | themselves, their name only |
| `share` | `share/<member>/<title>` | its author |
| `reading` | `reading/<member>/<title>` | its author |
| `comment` | a random id | its author |
| `reaction` | `reaction/<member>/<comment>` | its author |
| `resolved` | `resolved/<comment>` | everyone who sees the comment |
| `pin` | `pin/<title>` | everyone |

`<title>` is the SHA-256 of the key the app knows a title by, so one member can't have two records for the same one.
