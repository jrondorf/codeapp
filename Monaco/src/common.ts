import * as monaco from "monaco-editor";
import { decodeBase64 } from "./utilities";
import { changeEditorThemeForColorScheme } from "./theme";
import { computeDiffForURI } from "./diff";
import { CodeStorage } from "./storage";
import { getService, IOpenerService } from "@codingame/monaco-vscode-api";
import { moveUndoHistory } from "./undo";
import { attachVimMode, detachVimMode } from "./vim";

const commonOptions = {
  automaticLayout: true,
  // Without this, WebKit versions that have the EditContext API would not use the
  // text area that the app looks for
  editContext: false,
};

export function createEditor(root: HTMLElement) {
  CodeStorage.editor = monaco.editor.create(root, {
    ...commonOptions,
    theme: "vs-dark",
    unicodeHighlight: {
      ambiguousCharacters: false,
    },
  });
  removeKeyboardButton(CodeStorage.editor);
  applyListeners(CodeStorage.editor);
  attachVimMode();
}

/**
 * The editor that is visible. In the diff view, this is the one with the changed text,
 * but options and models apply to both sides.
 */
export function currentEditor():
  | monaco.editor.IStandaloneCodeEditor
  | undefined {
  const diffEditor = CodeStorage.diffEditor;
  if (!diffEditor) return CodeStorage.editor;
  const modifiedEditor =
    diffEditor.getModifiedEditor() as monaco.editor.IStandaloneCodeEditor;
  return new Proxy(modifiedEditor, {
    get(target, property) {
      const owner: any =
        property === "updateOptions" || property === "setModel"
          ? diffEditor
          : target;
      const value = owner[property];
      return typeof value === "function" ? value.bind(owner) : value;
    },
  });
}

function removeKeyboardButton(editor: monaco.editor.ICodeEditor) {
  editor.getContribution("editor.contrib.iPadShowKeyboard")?.dispose();
}

let states: { [key: string]: monaco.editor.ICodeEditorViewState } = {};

export function setModel(base64Url: string) {
  if (!CodeStorage.editor) return;
  const model = monaco.editor.getModel(
    monaco.Uri.parse(decodeBase64(base64Url))
  );
  if (!model) return;
  CodeStorage.editor.setModel(model);
}

export function onRequestNewTextModel(
  base64Url: string,
  base64Content: string
) {
  if (!CodeStorage.editor) return;

  const existingModelUri = CodeStorage.editor.getModel()?.uri.toString();
  const state = CodeStorage.editor.saveViewState();
  if (existingModelUri && state) {
    states[existingModelUri] = state;
  }

  const newModelUri = monaco.Uri.parse(decodeBase64(base64Url));
  const existingModel = monaco.editor.getModel(newModelUri);
  const newModelContent = decodeBase64(base64Content);

  if (existingModel) {
    if (existingModel.getValue() !== newModelContent) {
      existingModel.setValue(newModelContent);
    }
    if (CodeStorage.editor.getModel() !== existingModel) {
      CodeStorage.editor.setModel(existingModel);
    }
  } else {
    const newModel = monaco.editor.createModel(
      newModelContent,
      undefined,
      newModelUri
    );
    CodeStorage.editor.setModel(newModel);
  }
}

export function renameModel(base64OldUrl: string, base64NewUrl: string) {
  const oldURL = decodeBase64(base64OldUrl);
  const newURL = decodeBase64(base64NewUrl);

  const model1 = monaco.editor.getModel(monaco.Uri.parse(oldURL));
  if (!model1) return;
  const model2 = monaco.editor.createModel(
    model1.getValue(),
    undefined,
    monaco.Uri.parse(newURL)
  );

  moveUndoHistory(model1, model2);
  model1.dispose();
}

export function setValueForModel(base64Url: string, base64Content: string) {
  const url = decodeBase64(base64Url);
  const model = monaco.editor.getModel(monaco.Uri.parse(url));
  if (!model || !CodeStorage.editor) return;

  if (CodeStorage.editor.getModel() === model) {
    CodeStorage.editor.executeEdits("code.app.native", [
      {
        range: model.getFullModelRange(),
        text: decodeBase64(base64Content),
        forceMoveMarkers: true,
      },
    ]);
  } else {
    model.setValue(decodeBase64(base64Content));
  }
}

function createEditorRootDOM(): HTMLDivElement | undefined {
  // Remove existing DOM
  document.getElementById("monaco-editor-root")?.remove();
  // Create editor DOM in body after div id="overlay"
  const overlay = document.getElementById("overlay");
  if (!overlay) return;
  const editorRoot = document.createElement("div");
  editorRoot.id = "monaco-editor-root";
  editorRoot.style = "width: 100%; height: 100vh; overflow: hidden";
  overlay.insertAdjacentElement("afterend", editorRoot);
  return editorRoot;
}

function disposeAllEditors() {
  if (CodeStorage.editor) {
    detachVimMode();
    CodeStorage.editor.dispose();
    CodeStorage.editor = undefined;
  }
  if (CodeStorage.diffEditor) {
    CodeStorage.diffEditor.getModifiedEditor().dispose();
    CodeStorage.diffEditor.getOriginalEditor().dispose();
    CodeStorage.diffEditor.dispose();
    CodeStorage.diffEditor = undefined;
  }
  const editorRoot = document.getElementById("monaco-editor-root");
  if (editorRoot) {
    editorRoot.innerHTML = "";
  }
}

export function switchToDiffView(
  base64OriginalText: string,
  base64ModifiedText: string,
  base64UrlOriginal: string,
  base64UrlModified: string
) {
  if (!CodeStorage.diffEditor) {
    disposeAllEditors();
    CodeStorage.diffEditor = monaco.editor.createDiffEditor(
      createEditorRootDOM()!,
      {
        enableSplitViewResizing: false,
        ...commonOptions,
        renderSideBySide: true,
      }
    );
    removeKeyboardButton(CodeStorage.diffEditor.getOriginalEditor());
    removeKeyboardButton(CodeStorage.diffEditor.getModifiedEditor());
    applyListeners(CodeStorage.diffEditor.getOriginalEditor());
    applyListeners(CodeStorage.diffEditor.getModifiedEditor());
  }

  const originalText = decodeBase64(base64OriginalText);
  const modifiedText = decodeBase64(base64ModifiedText);
  const originalUrl = decodeBase64(base64UrlOriginal);
  const modifiedUrl = decodeBase64(base64UrlModified);

  const originalUri = monaco.Uri.parse(originalUrl);
  const modifiedUri = monaco.Uri.parse(modifiedUrl);

  CodeStorage.diffEditor.setModel(null);
  monaco.editor.getModel(originalUri)?.dispose();
  monaco.editor.getModel(modifiedUri)?.dispose();

  const originalModel = monaco.editor.createModel(
    originalText,
    undefined,
    originalUri
  );

  const modifiedModel = monaco.editor.createModel(
    modifiedText,
    undefined,
    modifiedUri
  );

  CodeStorage.diffEditor.setModel({
    original: originalModel,
    modified: modifiedModel,
  });
}

export function switchToNormalView() {
  disposeAllEditors();
  createEditor(createEditorRootDOM()!);
  CodeStorage.editor?.getModel()?.dispose();
}

function reportChange(
  currentModel: monaco.editor.ITextModel,
  event: monaco.editor.IModelContentChangedEvent
) {
  // The app may have closed the file in the meantime
  if (currentModel.isDisposed()) return;
  const versionID = currentModel.getAlternativeVersionId();
  const content = currentModel.getValue();

  let startLineNumber = Number.NEGATIVE_INFINITY;
  let endLineNumber = Number.POSITIVE_INFINITY;
  event.changes.forEach((change) => {
    if (change.range.startLineNumber > startLineNumber) {
      startLineNumber = change.range.startLineNumber;
    }
    if (change.range.endLineNumber < endLineNumber) {
      endLineNumber = change.range.endLineNumber;
    }
  });
  const startOffset = currentModel.getOffsetAt({
    column: 0,
    lineNumber: startLineNumber,
  });

  const numberOfLines = currentModel.getLineCount();

  const endOffset =
    numberOfLines < endLineNumber
      ? startOffset
      : currentModel.getOffsetAt({
          column: currentModel.getLineLength(endLineNumber),
          lineNumber: endLineNumber,
        });

  (window as any).webkit.messageHandlers.toggleMessageHandler.postMessage({
    Event: "Content changed",
    VersionID: versionID,
    URI: currentModel.uri.toString(),
    currentContent: content,
    startOffset: startOffset,
    endOffset: endOffset,
  });
}

function applyListeners(instance: monaco.editor.ICodeEditor) {
  changeEditorThemeForColorScheme();

  (window as any).webkit.messageHandlers.toggleMessageHandler.postMessage({
    Event: "Editor Initialising",
  });

  instance.onDidChangeModel((event) => {
    if (!event.newModelUrl || !CodeStorage.editor) return;
    const newModel = event.newModelUrl.toString();

    if (newModel in states) {
      CodeStorage.editor.restoreViewState(states[newModel]);
    }

    (window as any).webkit.messageHandlers.toggleMessageHandler.postMessage({
      Event: "Request Diff Update",
      URI: newModel,
    });

    const position = instance.getPosition();
    if (!position) return;

    (window as any).webkit.messageHandlers.toggleMessageHandler.postMessage({
      Event: "Crusor Position changed",
      Column: position.column,
      lineNumber: position.lineNumber,
    });
  });

  instance.onDidFocusEditorText(() => {
    (window as any).webkit.messageHandlers.toggleMessageHandler.postMessage({
      Event: "focus",
    });
  });

  instance.onDidChangeCursorPosition((_event) => {
    const position = instance.getPosition();
    if (!position) return;
    (window as any).webkit.messageHandlers.toggleMessageHandler.postMessage({
      Event: "Crusor Position changed",
      Column: position.column,
      lineNumber: position.lineNumber,
    });
  });

  instance.onDidChangeModelContent((event) => {
    const currentModel = instance.getModel();
    if (!currentModel) return;

    const modelPath = currentModel.uri.toString();
    const originalUri = monaco.Uri.parse("original://" + modelPath);
    if (monaco.editor.getModel(originalUri)) {
      computeDiffForURI(modelPath);
    }

    if (event.isFlush) {
      return;
    }

    if (event.isUndoing || event.isRedoing) {
      // The model gets the version of the restored text after this event
      queueMicrotask(() => reportChange(currentModel, event));
    } else {
      reportChange(currentModel, event);
    }
  });
}

export async function applyGlobalListeners() {
  window
    .matchMedia("(prefers-color-scheme: dark)")
    .addEventListener("change", changeEditorThemeForColorScheme);

  monaco.editor.onDidChangeMarkers((_markers) => {
    (window as any).webkit.messageHandlers.toggleMessageHandler.postMessage({
      Event: "Markers updated",
      Markers: monaco.editor.getModelMarkers({}),
    });
  });

  monaco.editor.onWillDisposeModel((model) => {
    monaco.editor.setModelMarkers(model, "code.app.native", []);
  });

  const openerService = await getService(IOpenerService);
  openerService.setDefaultExternalOpener({
    openExternal: async (url) => {
      (window as any).webkit.messageHandlers.toggleMessageHandler.postMessage({
        Event: "Open URL",
        url: url,
      });
      return true;
    },
  });
}

export function goToNextDiff() {
  CodeStorage.diffEditor?.goToDiff("next");
}

export function goToPreviousDiff() {
  CodeStorage.diffEditor?.goToDiff("previous");
}
