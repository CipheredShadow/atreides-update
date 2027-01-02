# Development log: Circle in real time

Branch `feature/circle-realtime-v2`, started 2027-01-02 from `b36ff0fea4087a3a9accb270cea0b1562cd4a9a0` (version 0.22.0).

## Baseline

`./gradlew check :app:assembleDebug` passed on 2027-01-01 in 17m42s: 294 tests, 0 failed. Only README and CHANGELOG
changed between that run and the starting commit, so it wasn't repeated.

## Decisions

- **State, not an event log.** The server keeps the latest version of every record under one increasing sequence
  number. Catching up means asking for everything after a number, so there is no log to replay or to compact.
- **What the server withholds.** Comments for chosen friends, and comments closed until a date. Chapter locks stay on
  the phone: enforcing them on the server would upload private progress and break reading offline.
- **No change of who may read a comment after it was sent**, nor of when it opens. Nobody has to un-see anything.
- **The address of the server travels in the invitation**, so the app needs no rebuild for another server.

## Progress

- [x] 0.23.0 server and five-client proof: 30 tests pass on `workerd`, nothing deployed
- [x] 0.23.0 app: storage, syncing, joining, moving old data over. Tried in the emulator against the server on this
  computer: updating from 0.22.0, starting, inviting, live changes, losing the server and the network, force-closing,
  sending in the background, dated comments, removing a member, signing out
- [ ] 0.24.0 interface
- [ ] 0.25.0 matching, positions, backup, signing
