/** Typed task syntax: the checkbox appears on `]`, with no stray bullet or leading space. */
import { afterEach, beforeEach, describe, expect, test } from "vitest";
import { Editor } from "@tiptap/core";
import { createBlockExtensions } from "./blockExtensions";

let ed: Editor;
beforeEach(() => {
  ed = new Editor({
    element: document.createElement("div"),
    extensions: createBlockExtensions({ onPageLinkClick() {}, onBlockRefClick() {}, onTagClick() {} }),
    content: "",
  });
});
afterEach(() => ed.destroy());

/** Type like a keyboard: each character through handleTextInput (input rules). */
function typeText(text: string) {
  for (const ch of text) {
    const view = ed.view;
    const { from, to } = view.state.selection;
    const deflt = () => view.state.tr.insertText(ch, from, to);
    const handled = view.someProp("handleTextInput", (f: any) => f(view, from, to, ch, deflt));
    if (!handled) view.dispatch(deflt());
  }
}
const md = () => ((ed.storage as any).markdown.getMarkdown() as string).trim();
const count = (name: string) => {
  let n = 0;
  ed.state.doc.descendants((node) => { if (node.type.name === name) n++; });
  return n;
};

describe("typed task syntax", () => {
  for (const [typed, checked] of [["[]", false], ["[ ]", false], ["[x]", true], ["[X]", true], ["- []", false], ["- [ ]", false], ["* [x]", true]] as const) {
    test(`${JSON.stringify(typed)} becomes a task as soon as ] is typed`, () => {
      typeText(typed);
      expect(count("taskItem")).toBe(1);
      expect(count("bulletList")).toBe(0);
      expect(ed.state.doc.textContent).toBe("");
      let attr: unknown;
      ed.state.doc.descendants((n) => { if (n.type.name === "taskItem") attr = n.attrs.checked; });
      expect(attr).toBe(checked);
    });
  }

  test("the space typed after the box is dropped; later spaces are kept", () => {
    typeText("[ ] buy milk");
    expect(md()).toBe("- [ ] buy milk");
    typeText(" now");
    expect(md()).toBe("- [ ] buy milk now");
  });

  test("[x] or [] later in a line stays text", () => {
    typeText("see [x] and [] here");
    expect(count("taskItem")).toBe(0);
    expect(ed.state.doc.textContent).toBe("see [x] and [] here");
  });

  test("[[ is still a page link, not a task", () => {
    typeText("[[Page");
    expect(count("taskItem")).toBe(0);
  });
});
