/* --------------------------------------------------------------------------------------------
 * Copyright (c) 2024 TypeFox and others.
 * Licensed under the MIT License. See License.txt in the project root for license information.
 * ------------------------------------------------------------------------------------------ */

import * as monaco from "monaco-editor";
import editorWorker from "monaco-editor/esm/vs/editor/editor.worker.js?worker&url";
import extensionHostWorker from "@codingame/monaco-vscode-api/workers/extensionHost.worker?worker&url";
import textMateWorker from "@codingame/monaco-vscode-textmate-service-override/worker?worker&url";
import {
  getService,
  IFileService,
  initialize,
} from "@codingame/monaco-vscode-api";
import "vscode/localExtensionHost";
import getConfigurationServiceOverride from "@codingame/monaco-vscode-configuration-service-override";
import getExtensionServiceOverride from "@codingame/monaco-vscode-extensions-service-override";
import getLanguagesServiceOverride from "@codingame/monaco-vscode-languages-service-override";
import getQuickAccessServiceOverride from "@codingame/monaco-vscode-quickaccess-service-override";
import getTextmateServiceOverride from "@codingame/monaco-vscode-textmate-service-override";
import getThemeServiceOverride from "@codingame/monaco-vscode-theme-service-override";
import { whenReady as whenThemesReady } from "@codingame/monaco-vscode-theme-defaults-default-extension";
import "@codingame/monaco-vscode-all-language-default-extensions";
import "@codingame/monaco-vscode-typescript-language-features-default-extension";
import "@codingame/monaco-vscode-json-language-features-default-extension";
import "@codingame/monaco-vscode-css-language-features-default-extension";
import "@codingame/monaco-vscode-html-language-features-default-extension";
import {
  connectMonacoToLanguageServer,
  disconnectLanguageServer,
  isLanguageServiceConnected,
} from "./languageService";
import { Uri } from "vscode";
import { invalidateDecorations, provideOriginalTextForUri } from "./diff";
import { applyBase64AsTheme } from "./theme";
import {
  applyGlobalListeners,
  createEditor,
  currentEditor,
  goToNextDiff,
  goToPreviousDiff,
  onRequestNewTextModel,
  renameModel,
  setModel,
  setValueForModel,
  switchToDiffView,
  switchToNormalView,
} from "./common";
import { registerCommands } from "./commands";
import { toggleVimMode } from "./vim";

declare global {
  interface Window {
    monaco: typeof monaco;
    editor: monaco.editor.IStandaloneCodeEditor | undefined;

    // common features
    setModel: (base64Url: string) => void;
    onRequestNewTextModel: (base64Url: string, base64Content: string) => void;
    renameModel: (base64OldUrl: string, base64NewUrl: string) => void;
    setValueForModel: (base64Url: string, base64Content: string) => void;
    switchToDiffView: (
      base64OriginalText: string,
      base64ModifiedText: string,
      base64UrlOriginal: string,
      base64UrlModified: string
    ) => void;
    switchToNormalView: () => void;
    goToNextDiff: () => void;
    goToPreviousDiff: () => void;

    // language service
    connectMonacoToLanguageServer: (
      url: string,
      args: [string],
      base64PwdUrl: string,
      pwdBookmark: string,
      languageIdentifier: string
    ) => WebSocket;
    disconnectLanguageServer: () => void;
    isLanguageServiceConnected: () => boolean;

    // diff
    invalidateDecorations: () => void;
    provideOriginalTextForUri: (uri: string, base64Content: string) => void;

    // theme
    applyBase64AsTheme: (base64Theme: string) => void;

    // vim
    toggleVimMode: (enabled: boolean) => void;
  }
}

export function installInterface() {
  // Export Monaco Editor to global scope
  window.monaco = monaco;

  // Export Interface to global scope
  // The editor is replaced when the app shows a diff
  Object.defineProperty(window, "editor", { get: currentEditor });
  window.setModel = setModel;
  window.onRequestNewTextModel = onRequestNewTextModel;
  window.renameModel = renameModel;
  window.setValueForModel = setValueForModel;
  window.switchToDiffView = switchToDiffView;
  window.switchToNormalView = switchToNormalView;
  window.goToNextDiff = goToNextDiff;
  window.goToPreviousDiff = goToPreviousDiff;

  window.connectMonacoToLanguageServer = connectMonacoToLanguageServer;
  window.disconnectLanguageServer = disconnectLanguageServer;
  window.isLanguageServiceConnected = isLanguageServiceConnected;

  window.invalidateDecorations = invalidateDecorations;
  window.provideOriginalTextForUri = provideOriginalTextForUri;

  window.applyBase64AsTheme = applyBase64AsTheme;

  window.toggleVimMode = toggleVimMode;
}

const workers: { [label: string]: string } = {
  editorWorkerService: editorWorker,
  extensionHostWorkerMain: extensionHostWorker,
  TextMateWorker: textMateWorker,
};

export const configureMonacoWorkers = () => {
  window.MonacoEnvironment = {
    getWorkerUrl: (_moduleId, label) => new URL(workers[label], import.meta.url).toString(),
    getWorkerOptions: () => ({ type: "module" }),
  };
};

const workspaceUri = Uri.file("/workspace");

export const runClient = async () => {
  // Without the override of the model service, features find open files in Monaco's
  // models. With it, they would read them from the disk, which this page can't do.
  await initialize(
    {
      ...getConfigurationServiceOverride(),
      ...getExtensionServiceOverride({ enableWorkerExtensionHost: true }),
      ...getLanguagesServiceOverride(),
      ...getQuickAccessServiceOverride(),
      ...getTextmateServiceOverride(),
      ...getThemeServiceOverride(),
    },
    undefined,
    {
      workspaceProvider: {
        trusted: true,
        workspace: { folderUri: workspaceUri },
        open: async () => false,
      },
    }
  );
  await whenThemesReady();
  // This folder exists only in memory. VS Code looks for workspaces in it.
  await (await getService(IFileService)).createFolder(workspaceUri);

  registerCommands();
  installInterface();
  await applyGlobalListeners();
  createEditor(document.getElementById("monaco-editor-root")!);
};
