import react from "@vitejs/plugin-react";
import path from "node:path";
import { defineConfig } from "vite";

export default defineConfig({
  plugins: [react()],
  // Vercel serves the root public/ directory as static assets. This lets the
  // Vite SPA and the /api serverless function share one Vercel project/domain.
  base: "/",
  build: { outDir: path.resolve(__dirname, "../public"), emptyOutDir: true },
  resolve: { alias: { "@": path.resolve(__dirname, "src") } },
  server: {
    port: 5173,
    proxy: { "/api": { target: "http://localhost:4000", changeOrigin: true } },
  },
});
