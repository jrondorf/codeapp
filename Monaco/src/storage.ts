import * as monaco from "monaco-editor";

interface Storage {
  editor?: monaco.editor.IStandaloneCodeEditor;
  diffEditor?: monaco.editor.IStandaloneDiffEditor;
  customDarkTheme?: any;
  customLightTheme?: any;
  languageClientWebSocket?: WebSocket;
}

export const CodeStorage: Storage = {};
