# Putting the server online

Not done yet. One person does this once, with their own Cloudflare account. It needs Node.js.

1. Make a free account at https://dash.cloudflare.com/sign-up. Stay on the Free plan. If a step asks for a card, stop.
2. In this project:

   ```powershell
   cd backend
   npm ci
   npm test
   npx wrangler login
   npx wrangler deploy
   ```

   `login` opens the browser to approve it. `deploy` prints the address, which ends in `workers.dev`.
3. Choose a setup key and hand it to the server. The first line makes one and shows it. The second asks for it:

   ```powershell
   node -e "console.log(require('crypto').randomBytes(24).toString('base64url'))"
   npx wrangler secret put SETUP_KEY
   ```

   Keep it like a password. Don't put it in a file of the project or send it to anyone.
4. Open the Circle in the app, choose to start one, and enter the address and the key. The key works once.
5. Invite friends from the app.

## Later

- **A new version:** `npm ci`, `npm test`, `npx wrangler deploy`. What is stored stays.
- **The owner lost every phone:** set another `SETUP_KEY` as in step 3 and use it. It signs their old devices out.
- **Stop it for good:** `npx wrangler delete`. That deletes everything the server holds and can't be undone.
