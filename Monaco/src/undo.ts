import * as monaco from "monaco-editor";
import { StandaloneServices } from "@codingame/monaco-vscode-api";
import { isEditStackElement } from "@codingame/monaco-vscode-api/vscode/vs/editor/common/model/editStack";
import { IUndoRedoService } from "@codingame/monaco-vscode-api/vscode/vs/platform/undoRedo/common/undoRedo.service";

/**
 * Lets `target`, which has the same text as `source`, undo and redo the changes of `source`.
 * The versions continue from those of `source`, because the app compares them to know if a
 * file has unsaved changes.
 */
export function moveUndoHistory(
  source: monaco.editor.ITextModel,
  target: monaco.editor.ITextModel
) {
  const service = StandaloneServices.get(IUndoRedoService);
  const text = source.getValue();

  // Changes can only be added after the last one, so go there first
  let undone = 0;
  while (source.canRedo()) {
    source.redo();
    undone += 1;
  }
  target.setValue(source.getValue());
  service.removeElements(target.uri);

  for (const element of service.getElements(source.uri).past) {
    if (!isEditStackElement(element)) continue;
    element.setModel(target as any);
    service.pushElement(element);
  }
  while (undone > 0) {
    target.undo();
    undone -= 1;
  }
  if (target.getValue() !== text) {
    service.removeElements(target.uri);
    target.setValue(text);
  }
  service.removeElements(source.uri);

  const versions = target as any;
  versions._overwriteVersionId(source.getVersionId());
  versions._overwriteAlternativeVersionId(source.getAlternativeVersionId());
}
