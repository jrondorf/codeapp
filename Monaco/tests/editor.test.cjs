// Runs the calls that the app makes (see MonacoImplementation.swift) against a built bundle.
// Usage: node tests/editor.test.cjs [bundle directory] [chromium|webkit] [part of the name of a test]
const fs = require("fs");
const http = require("http");
const path = require("path");
const assert = require("assert/strict");
const playwright = require("playwright");

const bundle = path.resolve(process.argv[2] || path.join(__dirname, "../monaco-textmate.bundle"));
const browserName = process.argv[3] || "chromium";
const only = process.argv[4];
const themes = path.join(__dirname, "../../Themes");

const types = {
  ".html": "text/html", ".js": "text/javascript", ".css": "text/css", ".json": "application/json",
  ".wasm": "application/wasm", ".ttf": "font/ttf", ".woff": "font/woff", ".woff2": "font/woff2",
};

const server = http.createServer((request, response) => {
  const file = path.join(bundle, decodeURIComponent(new URL(request.url, "http://localhost").pathname));
  if (!file.startsWith(bundle) || !fs.existsSync(file) || !fs.statSync(file).isFile()) {
    response.writeHead(404).end();
    return;
  }
  const type = types[path.extname(file)] || "application/octet-stream";
  response.writeHead(200, { "Content-Type": type });
  fs.createReadStream(file).pipe(response);
});

const base64 = (text) => Buffer.from(text, "utf8").toString("base64");
const theme = (name) => fs.readFileSync(path.join(themes, name), "utf8");

class Editor {
  constructor(page) {
    this.page = page;
    this.errors = [];
  }

  static async open(browser, prepare = async () => {}) {
    const context = await browser.newContext({
      viewport: { width: 1100, height: 800 },
      colorScheme: "dark",
      userAgent:
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15) AppleWebKit/605.1.15 (KHTML, like Gecko) CodeApp",
    });
    const page = await context.newPage();
    const editor = new Editor(page);
    page.on("pageerror", (error) => editor.errors.push(String(error.stack || error)));
    await prepare(page);
    await page.addInitScript(() => {
      window.events = [];
      const handler = {
        // WKWebView copies messages in the same way
        postMessage: (message) => window.events.push(structuredClone(message)),
      };
      window.webkit = { messageHandlers: { toggleMessageHandler: handler } };
    });
    const start = Date.now();
    await page.goto(`http://localhost:${server.address().port}/index.html`);
    await editor.waitForEvent("Editor Initialising");
    editor.startTime = Date.now() - start;
    return editor;
  }

  run(script) {
    return this.page.evaluate(script);
  }

  events(name) {
    return this.page.evaluate((name) => window.events.filter((e) => e.Event === name), name);
  }

  clearEvents() {
    return this.page.evaluate(() => void (window.events.length = 0));
  }

  async waitForEvent(name, matches = () => true, timeout = 20000) {
    return this.waitFor(async () => (await this.events(name)).find(matches), `event ${name}`, timeout);
  }

  async waitFor(check, what, timeout = 20000) {
    const end = Date.now() + timeout;
    for (;;) {
      const result = await check();
      if (result) return result;
      if (Date.now() > end) throw new Error(`Timeout: ${what}`);
      await this.page.waitForTimeout(50);
    }
  }

  openFile(url, content) {
    return this.run(`onRequestNewTextModel('${base64(url)}', '${base64(content)}')`);
  }

  text() {
    return this.run("editor.getValue()");
  }

  async close() {
    await this.page.context().close();
  }
}

const folder = "file:///private/var/mobile/Bob's%20project";
const tests = {
  async "opens files and reports their exact URL"(editor) {
    for (const name of ["a%20b.txt", "%C3%A9%F0%9F%98%80.txt", "a%23b%25.txt", "a(1).txt"]) {
      await editor.clearEvents();
      await editor.openFile(`${folder}/${name}`, `text ${name} \u{e9}\u{1f600}`);
      assert.equal(await editor.text(), `text ${name} \u{e9}\u{1f600}`);
      const event = await editor.waitForEvent("Request Diff Update");
      // Same as in the first versions, because the app looks up files by it
      assert.equal(event.URI, `${folder}/${name}`.replace("'", "%27").replace("(", "%28").replace(")", "%29"));
      await editor.run(`setModel('${base64(`${folder}/${name}`)}')`);
    }
    // The first file is still there, and keeps the same URL
    await editor.run(`setModel('${base64(`${folder}/a%20b.txt`)}')`);
    assert.equal(await editor.text(), "text a%20b.txt \u{e9}\u{1f600}");
  },

  async "reports typed text and the position of the cursor"(editor) {
    await editor.openFile(`${folder}/type.txt`, "one\ntwo\n");
    await editor.run("editor.focus()");
    assert.ok(await editor.run("document.activeElement.tagName == 'TEXTAREA'"), "editorInFocus");
    await editor.waitForEvent("focus");
    await editor.clearEvents();
    await editor.page.keyboard.type("ab(");
    assert.match(await editor.text(), /^ab\(\)?one\ntwo\n$/);
    const text = await editor.text();
    const event = await editor.waitForEvent("Content changed", (e) => e.currentContent === text);
    assert.ok(event.URI.endsWith("/type.txt"));
    assert.ok(Number.isInteger(event.VersionID));
    const cursor = await editor.waitForEvent("Crusor Position changed", (e) => e.Column === 4);
    assert.equal(cursor.lineNumber, 1);
  },

  async "undo, redo and changes by the app"(editor) {
    const url = `${folder}/undo.txt`;
    await editor.openFile(url, "one");
    await editor.run("editor.setPosition({lineNumber: 1, column: 4})");
    await editor.run(`editor.trigger('keyboard', 'type', {text: ' two'})`);
    assert.equal(await editor.text(), "one two");
    await editor.run("editor.getModel().undo()");
    assert.equal(await editor.text(), "one");
    await editor.run("editor.getModel().redo()");
    assert.equal(await editor.text(), "one two");
    // The app compares the versions to know if a file has unsaved changes
    const versions = (await editor.events("Content changed")).map((e) => [e.currentContent, e.VersionID]);
    const typed = versions.find(([text]) => text === "one two")[1];
    assert.deepEqual(versions.slice(-2), [["one", 1], ["one two", typed]]);
    await editor.run(`setValueForModel('${base64(url)}', '${base64("new")}')`);
    assert.equal(await editor.text(), "new");
    await editor.run("editor.getModel().undo()");
    assert.equal(await editor.text(), "one two");
    await editor.run("editor.setSelection({startLineNumber: 1, startColumn: 1, endLineNumber: 1, endColumn: 4})");
    assert.equal(await editor.run("editor.getModel().getValueInRange(editor.getSelection())"), "one");
    await editor.run(
      "editor.executeEdits('source',[{identifier: {major: 1, minor: 1}, range: editor.getSelection(), text: 'pasted', forceMoveMarkers: true}])");
    assert.equal(await editor.text(), "pasted two");
  },

  async "tabs or spaces"(editor) {
    const setIndentation = (mode, tabSize) => editor.run(`(() => {
      window.codeAppIndentation = { mode: "${mode}", tabSize: ${tabSize} };
      const apply = (model) => {
        const { mode, tabSize } = window.codeAppIndentation;
        if (mode === "automatic") {
          model.detectIndentation(true, tabSize);
        } else {
          model.updateOptions({ insertSpaces: mode === "spaces", tabSize });
        }
      };
      monaco.editor.getModels().forEach(apply);
      if (!window.codeAppIndentationListener) {
        window.codeAppIndentationListener = monaco.editor.onDidCreateModel(apply);
      }
      return true;
    })();`);
    const insertTab = () => editor.run("editor.setPosition({lineNumber: 1, column: 1}); editor.trigger('keyboard', 'tab')");
    await setIndentation("tabs", 4);
    await editor.openFile(`${folder}/indent.txt`, "a");
    await insertTab();
    assert.equal(await editor.text(), "\ta");
    await setIndentation("spaces", 2);
    await insertTab();
    assert.equal(await editor.text(), "  \ta");
    await setIndentation("automatic", 4);
    await editor.openFile(`${folder}/tabs.py`, "def f():\n\treturn 1\n\treturn 2\n");
    assert.equal(await editor.run("editor.getModel().getOptions().insertSpaces"), false);
  },

  async "rulers, and suggestions without Enter"(editor) {
    await editor.openFile(`${folder}/options.txt`, "a");
    await editor.run("editor.updateOptions({rulers: [80, 100]})");
    await editor.run("editor.updateOptions({acceptSuggestionOnEnter: 'off'})");
    await editor.waitFor(() => editor.run("document.querySelectorAll('.view-ruler').length === 2"), "rulers", 5000);
    assert.equal(await editor.run("editor.getOption(monaco.editor.EditorOption.acceptSuggestionOnEnter)"), "off");
  },

  async "pastes into the find widget if it is focused"(editor) {
    const paste = (text) => editor.run(`(() => {
      const text = decodeURIComponent(escape(window.atob('${base64(text)}')));
      const focused = document.activeElement;
      if (focused && focused.closest('.find-widget')) {
        document.execCommand('insertText', false, text);
      } else {
        editor.executeEdits('source', [{
          identifier: {major: 1, minor: 1}, range: editor.getSelection(),
          text, forceMoveMarkers: true
        }]);
      }
      return true;
    })();`);
    await editor.openFile(`${folder}/paste.txt`, "a");
    await editor.run("editor.focus(); editor.setPosition({lineNumber: 1, column: 1})");
    await paste("\u{e9} ");
    assert.equal(await editor.text(), "\u{e9} a");
    await editor.run("editor.trigger('', 'actions.find')");
    await editor.waitFor(() => editor.run("!!document.activeElement.closest('.find-widget')"), "find widget");
    await paste("b'\u{e9}");
    assert.equal(await editor.run("document.activeElement.value"), "b'\u{e9}");
    assert.equal(await editor.text(), "\u{e9} a");
  },

  async "renamed files keep their text and undo history"(editor) {
    const [oldURL, newURL] = [`${folder}/old.txt`, `${folder}/new.js`];
    await editor.openFile(oldURL, "one");
    await editor.run("editor.setPosition({lineNumber: 1, column: 4}); editor.trigger('keyboard', 'type', {text: ' two'})");
    const version = await editor.run("editor.getModel().getAlternativeVersionId()");
    await editor.run("editor.setPosition({lineNumber: 1, column: 1}); editor.pushUndoStop(); editor.trigger('keyboard', 'type', {text: 'x'}); editor.getModel().undo()");
    await editor.run(`renameModel('${base64(oldURL)}', '${base64(newURL)}')`);
    await editor.run(`setModel('${base64(newURL)}')`);
    assert.equal(await editor.text(), "one two");
    assert.equal(await editor.run("editor.getModel().getLanguageId()"), "javascript");
    await editor.run("editor.getModel().undo()");
    assert.equal(await editor.text(), "one");
    await editor.run("editor.getModel().redo()");
    assert.equal(await editor.text(), "one two");
    assert.equal(await editor.run("editor.getModel().getAlternativeVersionId()"), version);
    assert.equal(
      await editor.run("monaco.editor.getModels().filter(m => m.uri.path.endsWith('/old.txt')).length"), 0);
  },

  async "marks changed lines"(editor) {
    const url = `${folder}/marks.txt`;
    await editor.openFile(url, "1\n2 changed\n3\nadded\n4\n6\n");
    const event = await editor.waitForEvent("Request Diff Update", (e) => e.URI.endsWith("/marks.txt"));
    await editor.run(`provideOriginalTextForUri(\`${event.URI}\`, \`${base64("1\n2\n3\n4\n5\n6\n")}\`)`);
    for (const name of ["added", "modified", "deleted"]) {
      await editor.waitFor(() => editor.run(`document.querySelectorAll('.${name}Background').length === 1`), name);
    }
    await editor.run("editor.focus(); editor.setPosition({lineNumber: 1, column: 2})");
    await editor.page.keyboard.type("x");
    await editor.waitFor(() => editor.run("document.querySelectorAll('.modifiedBackground').length === 2"), "update");
    await editor.run("invalidateDecorations()");
    await editor.waitFor(() => editor.run("document.querySelectorAll('.addedBackground').length === 0"), "removal");
  },

  async "uses the themes of the app"(editor) {
    const color = (selector) =>
      editor.run(`getComputedStyle(document.querySelector('${selector}')).backgroundColor`);
    await editor.openFile(`${folder}/theme.js`, "const a = 'text' // comment\n");
    const seen = new Set();
    for (const name of fs.readdirSync(themes).filter((f) => f.endsWith(".json"))) {
      const value = JSON.parse(theme(name));
      if (value.type !== "dark") continue;
      await editor.run(`applyBase64AsTheme('${base64(theme("vs-light-plus-theme.json"))}')`);
      await editor.run(`applyBase64AsTheme('${base64(theme(name))}')`);
      const background = value.colors["editor.background"];
      if (!background) continue;
      const rgb = background.slice(1, 7).match(/../g).map((x) => parseInt(x, 16)).join(", ");
      await editor.waitFor(async () => (await color(".monaco-editor")).includes(rgb), `${name} ${rgb}`, 5000);
      seen.add(
        await editor.waitFor(
          () => editor.run(`[...document.querySelectorAll('.view-line span span')].map(s => getComputedStyle(s).color).join()`),
          "tokens"));
    }
    assert.ok(seen.size > 3, `${seen.size} different token colors`);
  },

  async "highlights the languages"(editor) {
    const samples = {
      "a.py": "def f(x):\n    return 'a' # c", "a.js": "const f = () => 'a' // c",
      "a.ts": "let a: string = 'a' // c", "a.c": "int main() { return 0; } // c",
      "a.cpp": "class A { int b = 1; }; // c", "a.php": "<?php echo 'a'; // c", "a.html": "<p class='a'>b</p><!-- c -->",
      "a.css": "p { color: red } /* c */", "a.json": '{"a": [1, true]}', "a.md": "# Title\n**b** `c`",
      "a.java": "class A { int b = 1; } // c", "a.swift": "let a = \"b\" // c", "a.rs": "fn main() { let a = 1; } // c",
      "a.go": "func main() { a := 1 } // c", "a.sh": "echo 'a' # c", "a.sql": "SELECT * FROM a -- c",
      "a.yaml": "a: 'b' # c", "a.xml": "<a b='c'>d</a>", "a.rb": "def a; 'b' end # c", "a.lua": "local a = 'b' -- c",
    };
    for (const [name, text] of Object.entries(samples)) {
      await editor.openFile(`${folder}/${name}`, text);
      await editor.waitFor(
        () => editor.run("new Set([...document.querySelectorAll('.view-line span span')].map(s => s.className)).size >= 3"),
        `highlighting of ${name}`, 10000);
    }
  },

  async "highlights the word at the cursor"(editor) {
    await editor.openFile(`${folder}/words.txt`, "word other word\nother word\n");
    await editor.run("editor.focus(); editor.setPosition({lineNumber: 1, column: 2})");
    await editor.waitFor(
      () => editor.run("document.querySelectorAll('.wordHighlightText, .wordHighlight').length === 3"), "words", 8000);
  },

  async "vim mode"(editor) {
    await editor.openFile(`${folder}/vim.txt`, "one\ntwo\n");
    await editor.run("editor.focus(); toggleVimMode(true)");
    await editor.waitForEvent("vim.mode.change", (e) => e.newMode === "--NORMAL--");
    await editor.page.keyboard.type("dd");
    assert.equal(await editor.text(), "two\n");
    await editor.page.keyboard.type("i");
    await editor.waitForEvent("vim.mode.change", (e) => e.newMode === "--INSERT--");
    await editor.page.keyboard.type("x");
    assert.equal(await editor.text(), "xtwo\n");
    await editor.page.keyboard.press("Escape");
    await editor.page.keyboard.type("V");
    await editor.waitForEvent("vim.mode.change", (e) => e.newMode === "--VISUAL LINE--");
    await editor.page.keyboard.press("Escape");
    await editor.run("toggleVimMode(false)");
    await editor.page.keyboard.type("d");
    assert.match(await editor.text(), /d/);
  },

  async "diff view"(editor) {
    const [oldURL, newURL] = [`git:///Bob's%20project/diff.js`, `${folder}/diff.js`];
    const original = Array.from({ length: 200 }, (_, i) => `line ${i}`);
    const modified = original.map((line, i) => (i === 20 || i === 150 ? line + " changed" : line));
    const show = () => editor.run(
      `switchToDiffView('${base64(original.join("\n"))}','${base64(modified.join("\n"))}','${base64(oldURL)}','${base64(newURL)}')`);
    await show();
    assert.ok(await editor.run("document.getElementsByClassName('monaco-diff-editor').length > 0"));
    await editor.waitFor(() => editor.run("document.querySelectorAll('.char-insert, .line-insert').length > 0"), "changes");
    await editor.run("goToNextDiff()");
    await editor.run("goToNextDiff()");
    await editor.run("goToPreviousDiff()");
    await show();
    await editor.run("editor.updateOptions({fontSize: 22}); editor.updateOptions({renderSideBySide: false})");
    assert.ok(await editor.run(
      "monaco.editor.getDiffEditors()[0].getOriginalEditor().getOption(monaco.editor.EditorOption.fontSize) === 22"));
    await editor.waitFor(() => editor.run("!document.querySelector('.monaco-diff-editor.side-by-side')"), "inline view");
    assert.ok(await editor.run("editor.getActions().length > 100"));
    await editor.run("editor.setModel()");
    await editor.run("switchToNormalView()");
    assert.equal(await editor.run("document.getElementsByClassName('monaco-diff-editor').length"), 0);
    // `editor` has to be the new one
    await editor.openFile(newURL, "text");
    assert.equal(await editor.text(), "text");
    await editor.run("editor.focus()");
    await editor.clearEvents();
    await editor.page.keyboard.type("a");
    await editor.waitForEvent("Content changed", (e) => e.currentContent === "atext");
  },

  async "options, view state and commands"(editor) {
    await editor.openFile(`${folder}/options.js`, Array.from({ length: 300 }, (_, i) => `// ${i} word`).join("\n"));
    for (const options of [
      "automaticLayout: true, lineNumbersMinChars: 5", "fontSize: 20", "autoClosingBrackets: false",
      "minimap: {enabled: false}", "lineNumbers: false", "lineNumbers: true", "smoothScrolling: true",
      "readOnly: true, domReadOnly: true", "readOnly: false, domReadOnly: false", "tabSize: 2",
      "renderWhitespace: 'all'", "wordWrap: 'on'", 'fontFamily: "Menlo"',
    ]) {
      await editor.run(`editor.updateOptions({${options}})`);
    }
    assert.equal(await editor.run("editor.getOption(monaco.editor.EditorOption.fontSize)"), 20);
    await editor.run("editor.revealLine(250)");
    await editor.run("editor.setPosition({lineNumber: 250, column: 3})");
    const state = await editor.run("JSON.stringify(editor.saveViewState())");
    await editor.run("editor.setPosition({lineNumber: 1, column: 1})");
    await editor.run(`editor.restoreViewState(${state})`);
    assert.equal(await editor.run("editor.getPosition().lineNumber"), 250);

    const actions = await editor.run("editor.getActions().map((e) => {return {id: e.id, label: e.label}})");
    assert.ok(actions.every((a) => typeof a.id === "string" && typeof a.label === "string" && a.label));
    assert.ok(actions.length > 100);

    await editor.run("editor.focus(); editor.getAction('actions.find').run()");
    await editor.waitFor(() => editor.run("!!document.querySelector('.find-widget.visible')"), "search");
    await editor.run("editor.trigger('', 'closeFindWidget')");
    for (const command of ["editor.action.quickCommand", "editor.action.gotoLine"]) {
      await editor.run(`editor.focus(); editor.trigger('', '${command}')`);
      await editor.waitFor(
        () => editor.run("[...document.querySelectorAll('.quick-input-widget')].some(e => e.style.display !== 'none')"), command);
      await editor.page.keyboard.press("Escape");
    }
    // Command + Shift + K, as in the settings for shortcuts
    await editor.run("editor.addCommand(2048 | 1024 | 41, () => editor.trigger('', 'editor.action.commentLine', null), '');");
    await editor.run("editor.setModel()");
    assert.equal(await editor.run("editor.getModel()"), null);
    await editor.run("monaco.editor.getModels().forEach(model => model.dispose());");
    assert.equal(await editor.run("monaco.editor.getModels().length"), 0);
  },

  async "opens links in the app"(editor) {
    await editor.openFile(`${folder}/link.txt`, "https://example.com/a?b=c\n");
    await editor.run("editor.focus(); editor.setPosition({lineNumber: 1, column: 5})");
    await editor.waitFor(() => editor.run("document.querySelectorAll('.detected-link').length > 0"), "link");
    await editor.run("editor.getAction('editor.action.openLink').run()");
    const event = await editor.waitForEvent("Open URL");
    assert.equal(event.url, "https://example.com/a?b=c");
  },

  async "problems and completion of the built-in languages"(editor) {
    const plain = (value) =>
      value === null || ["string", "number", "boolean"].includes(typeof value) ||
      (Array.isArray(value) ? value.every(plain) : Object.values(value).every((v) => v === undefined || plain(v)));
    for (const [name, text] of [["a.json", '{"a": }'], ["a.css", "p { color }"]]) {
      await editor.clearEvents();
      await editor.openFile(`${folder}/problems-${name}`, text);
      const event = await editor.waitForEvent("Markers updated", (e) => e.Markers.some((m) => m.resource.path.endsWith(`problems-${name}`)));
      for (const marker of event.Markers) {
        assert.ok(plain(JSON.parse(JSON.stringify(marker))));
        for (const key of ["startLineNumber", "startColumn", "endLineNumber", "endColumn", "severity"]) {
          assert.ok(Number.isInteger(marker[key]), key);
        }
        for (const key of ["message", "owner"]) assert.equal(typeof marker[key], "string", key);
      }
    }
    await editor.openFile(`${folder}/completion.js`, "const text = 'a';\ntext.toUpp");
    await editor.run("editor.focus(); editor.setPosition({lineNumber: 2, column: 11}); editor.trigger('', 'editor.action.triggerSuggest')");
    await editor.waitFor(
      () => editor.run("[...document.querySelectorAll('.suggest-widget .monaco-list-row')].some(e => e.textContent.includes('toUpperCase'))"),
      "completion");
  },
};

/** Takes the place of the app extension and the language server in it */
function installLanguageServer() {
  window.received = [];
  window.WebSocket = class {
    static OPEN = 1;
    constructor(url) {
      this.url = url;
      this.readyState = 0;
      setTimeout(() => {
        this.readyState = 1;
        this.onopen?.({});
      });
    }
    close() {
      this.readyState = 3;
      setTimeout(() => this.onclose?.({ code: 1000, reason: "" }));
    }
    send(data) {
      const message = JSON.parse(data);
      window.received.push(message);
      const reply = (body) =>
        setTimeout(() => this.onmessage?.({ data: JSON.stringify({ jsonrpc: "2.0", ...body }) }));
      const uri = message.params?.textDocument?.uri;
      const word = (line) => ({ start: { line, character: 0 }, end: { line, character: 3 } });
      const results = {
        initialize: () => ({
          capabilities: {
            textDocumentSync: 1, completionProvider: {}, hoverProvider: true, definitionProvider: true, renameProvider: true,
          },
        }),
        "textDocument/completion": () => [{ label: "server_item" }],
        "textDocument/definition": () => [{ uri, range: word(0) }],
        "textDocument/rename": () => ({
          changes: { [uri]: [0, 2].map((line) => ({ range: word(line), newText: message.params.newName })) },
        }),
      };
      if (message.method === "textDocument/didOpen") {
        reply({
          method: "textDocument/publishDiagnostics",
          params: { uri, diagnostics: [{ range: word(0), severity: 1, message: "from the server", source: "test" }] },
        });
      }
      if (message.id !== undefined && message.method) {
        reply({ id: message.id, result: results[message.method]?.() ?? null });
      }
    }
  };
}

async function languageServerTest(browser) {
  const editor = await Editor.open(browser, (page) => page.addInitScript(installLanguageServer));
  const received = () => editor.run("window.received");
  try {
    await editor.openFile(`${folder}/server.py`, "abc = 1\n\nabc\n");
    await editor.run(
      `void connectMonacoToLanguageServer("ws://127.0.0.1:50002/", ["pylsp"], "${base64(folder)}", "bookmark", "python")`);
    await editor.waitFor(async () => (await received()).some((m) => m.method === "textDocument/didOpen"), "didOpen");
    assert.deepEqual((await received())[0], { args: ["pylsp"], redirectStderr: false, workingDirectoryBookmark: "bookmark", isLanguageService: true });
    const initialize = (await received()).find((m) => m.method === "initialize");
    assert.equal(decodeURIComponent(initialize.params.workspaceFolders[0].uri), decodeURIComponent(folder));
    assert.ok(await editor.run("isLanguageServiceConnected()"));
    const event = await editor.waitForEvent("Markers updated", (e) => e.Markers.some((m) => m.message === "from the server"));
    assert.ok(event);
    await editor.run("editor.focus(); editor.setPosition({lineNumber: 2, column: 1}); editor.trigger('', 'editor.action.triggerSuggest')");
    await editor.waitFor(() => editor.run("document.querySelector('.suggest-widget')?.textContent.includes('server_item')"), "completion");
    await editor.page.keyboard.press("Escape");
    await editor.run("editor.focus(); editor.setPosition({lineNumber: 3, column: 2}); editor.trigger('', 'editor.action.revealDefinition')");
    await editor.waitFor(() => editor.run("editor.getPosition().lineNumber === 1"), "definition", 5000);
    await editor.run("editor.trigger('', 'editor.action.rename')");
    await editor.waitFor(() => editor.run("document.activeElement.classList.contains('rename-input')"), "rename", 5000);
    await editor.page.keyboard.type("xyz");
    await editor.page.keyboard.press("Enter");
    await editor.waitFor(() => editor.run("editor.getValue() === 'xyz = 1\\n\\nxyz\\n'"), "renamed", 5000);
    await editor.run("disconnectLanguageServer()");
    await editor.waitForEvent("Language Server Connection Dropped", (e) => e.languageIdentifier === "python");
    assert.equal(await editor.run("isLanguageServiceConnected()"), false);
  } finally {
    await editor.close();
  }
}

(async () => {
  await new Promise((resolve) => server.listen(0, "localhost", resolve));
  const browser = await playwright[browserName].launch();
  let failed = 0;
  const run = async (name, test) => {
    const start = Date.now();
    try {
      await test();
      console.log(`ok   ${name} (${Date.now() - start} ms)`);
    } catch (error) {
      failed += 1;
      console.log(`FAIL ${name}\n     ${String(error.stack).split("\n").slice(0, 8).join("\n     ")}`);
    }
  };
  const times = [];
  const names = [...Object.keys(tests), "language server"];
  const results = [];
  // Pages do not depend on each other
  const queue = names.filter((name) => !only || name.includes(only));
  await Promise.all(Array.from({ length: 3 }, async () => {
    for (let name; (name = queue.shift()); ) {
      await run(name, async () => {
        if (name === "language server") return languageServerTest(browser);
        const editor = await Editor.open(browser);
        times.push(editor.startTime);
        try {
          await tests[name](editor);
        } finally {
          results.push(...editor.errors.map((e) => `${name}: ${e.split("\n").slice(0, 3).join(" | ")}`));
          await editor.close();
        }
      });
    }
  }));
  if (times.length) console.log(`start: ${Math.min(...times)} to ${Math.max(...times)} ms`);
  // VS Code cancels its requests with errors
  const unexpected = [...new Set(results)].filter((error) => !error.includes(": Canceled"));
  for (const error of unexpected) console.log(`FAIL error in the page: ${error}`);
  failed += unexpected.length;
  await browser.close();
  server.close();
  console.log(failed ? `${failed} failed` : `all passed`);
  process.exit(failed ? 1 : 0);
})();
