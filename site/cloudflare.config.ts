// Deploy only the checked static files in ./dist: cd site && npm run deploy
import { defineConfig } from "cf/config";

export default defineConfig({
  worker: {
    name: "aither-computer",
    compatibilityDate: "2026-11-01",
    domains: ["aither.computer", "www.aither.computer"],
    assets: { notFoundHandling: "404-page" },
  },
});
