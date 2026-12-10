import { defineConfig } from "vite";
import { svelte } from "@sveltejs/vite-plugin-svelte";

// Record generated assets only. Files copied from public/ can keep stable names.
const immutableAssets = {
  name: "splash-immutable-assets",
  generateBundle(_options, bundle) {
    this.emitFile({
      type: "asset",
      fileName: "__immutable-assets.json",
      source: JSON.stringify(Object.keys(bundle).filter((file) => file.startsWith("assets/")).sort()),
    });
  },
};

// `base: "./"` -> relative asset URLs (served from elyra://localhost/).
export default defineConfig({
  plugins: [svelte(), immutableAssets],
  base: "./",
  build: { outDir: "dist", emptyOutDir: true, target: "safari17" },
  server: { port: 5173, strictPort: true },
});
