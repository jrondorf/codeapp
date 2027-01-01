import * as monaco from "monaco-editor";
import { CommandsRegistry } from "@codingame/monaco-vscode-api/vscode/vs/platform/commands/common/commands";
import { IQuickInputService } from "@codingame/monaco-vscode-api";

/** The app uses the names of these commands in Monaco, but VS Code has others for them */
const quickAccessPrefixes = {
  "editor.action.quickCommand": ">",
  "editor.action.gotoLine": ":",
  "editor.action.quickOutline": "@",
};

export function registerCommands() {
  for (const [id, prefix] of Object.entries(quickAccessPrefixes)) {
    CommandsRegistry.registerCommand(id, (accessor) => {
      accessor.get(IQuickInputService).quickAccess.show(prefix);
    });
  }
  monaco.editor.addKeybindingRules([
    { keybinding: monaco.KeyCode.F1, command: "editor.action.quickCommand" },
    {
      keybinding: monaco.KeyMod.WinCtrl | monaco.KeyCode.KeyG,
      command: "editor.action.gotoLine",
    },
  ]);
}
