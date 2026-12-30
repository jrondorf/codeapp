/* --------------------------------------------------------------------------------------------
 * Copyright (c) 2024 TypeFox and others.
 * Licensed under the MIT License. See LICENSE in the package root for license information.
 * ------------------------------------------------------------------------------------------ */

import { defineConfig, type Plugin } from "vite";
import vsixPlugin from "@codingame/monaco-vscode-rollup-vsix-plugin";

// The packages of the extensions contain source maps, which take up half of the bundle
const removeSourceMaps: Plugin = {
  name: "remove-source-maps",
  enforce: "post",
  generateBundle(_options, bundle) {
    for (const name of Object.keys(bundle)) {
      if (name.endsWith(".map")) delete bundle[name];
    }
  },
};

export default defineConfig({
  build: {
    outDir: "monaco-textmate.bundle",
    assetsDir: "assets",
    emptyOutDir: true,
    cssCodeSplit: false,
    sourcemap: false,
    rolldownOptions: {
      output: {
        name: "monaco-textmate",
        exports: "named",
        assetFileNames: (assetInfo) => {
          return `assets/${assetInfo.name}`;
        },
      },
    },
    // Older versions lack syntax that VS Code uses in regular expressions
    target: "safari16.4",
  },
  plugins: [vsixPlugin(), removeSourceMaps],
  worker: {
    format: "es",
  },
});
