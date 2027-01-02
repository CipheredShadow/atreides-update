# Who can see and do what

## On the server

- Every request and message is checked against the device's session. Who wrote something is never taken from the message.
- Tokens are 256 random bits, and codes 100. Only their SHA-256 is stored. Codes work once and end after 7 days.
- Members change only what is theirs. Resolving a conversation and pinning a title are open to everyone who sees it.
- Bodies are checked field by field, and unknown fields dropped. Queries never contain what a member wrote.
- Removing a member or a device ends its session and its connection at once.
- Logs never contain what was written, and request logs are off.

## What it keeps back, and what it can't

- **Comments for chosen friends** are never sent to anyone else, and asking for one looks the same as one that isn't there.
- **Comments with a date** are sent without their words until then, by the server's clock.
- **Chapter and place locks are kept by the app.** The words are already on the phone, which hides them. Keeping them on
  the server would mean sending it everyone's progress and would break reading offline. They guard against spoilers, not
  against a friend who takes the app apart.
- **Progress is what each phone says it is.** Nothing can check it.
- **What was downloaded stays downloaded.** A removed member gets nothing new, but may still have what they had.

## Who else can read it

There is **no end-to-end encryption**. Connections are encrypted, but whoever holds the Cloudflare account could read
everything stored, comments for chosen friends included. So could Cloudflare.

## Never shared

The library, personal notes and highlights, reading history, accounts and passwords, files, and where they are.
