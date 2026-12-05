import { createApp } from "../backend-service/dist/app.js";
import { assertCryptoReady } from "../backend-service/dist/security/crypto.js";

// Vercel reuses warm function instances. Keep one Express app and its database
// pool per instance; do not call listen() in a serverless function.
assertCryptoReady();
const app = createApp();

export default app;
