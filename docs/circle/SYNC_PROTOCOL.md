# How the app and the server talk

Version 1. The types are in `backend/src/protocol.ts`, the checks in `backend/src/validation.ts`, and one example of
every change in `backend/tests/fixtures/protocol.json`, which the tests of both sides read.

## Joining, over HTTPS

Every request but the first two carries `Authorization: Bearer <token>`. A refusal is `{"code": "..."}`.

| Request | Who | Does |
|---|---|---|
| `POST /v1/setup {key, name, device}` | whoever has the key | makes the owner, or lets them back in with a new key |
| `POST /v1/join {code, name, device}` | whoever has a code | makes a member, or adds a device to the one it was made for |
| `GET /v1/devices` | members | their devices. The owner gets everyone's, and the open invitations |
| `DELETE /v1/devices/<id>` | members | signs one of their devices out. The owner can do so for anyone's |
| `POST /v1/logout` | members | signs this device out |
| `POST /v1/leave` | members, not the owner | leaves |
| `POST /v1/invites {member?}` | owner | a code that works once, for 7 days. With `member`, for another device of theirs |
| `DELETE /v1/invites/<id>` | owner | takes a code back |
| `DELETE /v1/members/<id>` | owner | removes a member and signs all their devices out |

## Syncing, over a WebSocket at `/v1/sync`

1. The app says `{"t":"hello","v":1,"cursor":<n>,"epoch":"<id>"}`.
2. The server answers `ready`. With `reset: true` the app drops its copy, as the server has another database.
3. It sends `records` in parts, each with the `cursor` that comes after it, then `synced`.
4. The app sends `{"t":"ops","ops":[...]}`, at most 50 at once. The server answers each one in an `ack`.
5. What anyone changes arrives as `records`.

A record has a `rev`, which counts its versions, and a `seq`, its place in the order of all changes. The app saves
records and cursor together, so it can stop anywhere. What is kept from a member still moves their cursor on.

- **Sent twice, done once.** An operation has an id of the app's choosing. For 30 days the server repeats its first answer.
- **Who wins.** The server's order decides, never a phone's clock. Editing a comment that changed since is a `conflict`.
- **Refused.** `invalid`, `forbidden`, `missing` and `conflict` are final for that operation. The rest can be tried later.
- **Closing codes.** 4001: signed out. 4002: another version of the protocol. 4003: this device connected again.
- **Pings** are those of the WebSocket protocol, which don't wake the server.

## Limits

5 members, 64 KB a message, 4,000 characters a comment, 300 changes at once refilled by 5 a second, and 10 wrong codes
in 10 minutes from one address.
