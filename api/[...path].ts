
// Cache the Express app across warm serverless invocations.
let appPromise: Promise<any> | undefined;

export default async function handler(req: any, res: any) {
  appPromise ??= (async () => {
    // Load ES modules dynamically instead of using require().
    const [appModule, cryptoModule] = await Promise.all([
      import("../backend-service/dist/app.js"),
      import("../backend-service/dist/security/crypto.js"),
    ]);

    cryptoModule.assertCryptoReady();

    return appModule.createApp();
  })();

  const app = await appPromise;

  return app(req, res);
}
