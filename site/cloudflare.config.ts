// The deploy settings of aither.computer. The site is a directory of
// static files that the Bend program in main.bend writes to ./dist.
//
//   cd site && npx cf deploy ./dist
import { defineConfig } from "cf/config";

export default defineConfig({
  worker: {
    name: "aither-computer",
    compatibilityDate: "2026-11-01",
    domains: ["aither.computer", "www.aither.computer"],
    assets: { notFoundHandling: "404-page" },
  },
});
