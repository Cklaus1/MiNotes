import { Extension, InputRule } from "@tiptap/core";
import { Plugin, PluginKey } from "@tiptap/pm/state";
import type { EditorState } from "@tiptap/pm/state";

/** Where a typed `[ ]` may become a task: a top-level paragraph, or the first
 * paragraph of a bullet-list item (`- [ ]`). Returns which, or null. */
function taskTarget(state: EditorState, pos: number): "paragraph" | "bullet" | null {
  const $from = state.doc.resolve(pos);
  if ($from.parent.type.name !== "paragraph") return null;
  if ($from.depth === 1) return "paragraph";
  if ($from.depth < 3) return null;
  const item = $from.node($from.depth - 1);
  const list = $from.node($from.depth - 2);
  if (item.type.name !== "listItem" || list.type.name !== "bulletList") return null;
  if ($from.index($from.depth - 1) !== 0) return null;
  return "bullet";
}

/**
 * Markdown task syntax typed as `[ ]` / `[]` / `[x]` at the start of a line, or
 * after `- ` / `* `.
 *
 * The checkbox appears as soon as `]` is typed — the user never sees a literal
 * `[]` (or a bullet with `[]` in it) waiting for the space TaskItem's own rule
 * needs. A space typed straight after it is dropped (see the plugin below), so
 * `[ ] task` typed from habit still gives "task", not " task".
 *
 * Typing `- ` first turns the line into a bullet list, so the `[ ]` lands inside a
 * bullet item, where TaskItem's own rule (`[ ] ` at the start of a plain
 * paragraph) can't wrap it — this rule converts that bullet item into a task item.
 * `[ ]`, `[]` and `[x]` are accepted (x in either case → checked).
 */
export const TaskListInputRule = Extension.create({
  name: "taskListInputRule",
  // Run before TaskItem's wrapping rule (which matches the same text but can't apply here).
  priority: 1000,

  addInputRules() {
    return [
      new InputRule({
        // `]` closes the box; a trailing space is still accepted (pasted/IME text).
        find: /^\s*\[([ xX]?)\]\s?$/,
        handler: ({ state, range, match, chain }) => {
          const target = taskTarget(state, range.from);
          if (!target) return null;
          if (!state.schema.nodes.taskList || !state.schema.nodes.taskItem) return null;
          const checked = (match[1] ?? "").toLowerCase() === "x";
          chain()
            .deleteRange(range)
            .toggleTaskList()
            .updateAttributes("taskItem", { checked })
            .run();
        },
      }),
    ];
  },

  addProseMirrorPlugins() {
    return [
      new Plugin({
        key: new PluginKey("taskListLeadingSpace"),
        props: {
          // A space at the very start of an empty task item is never wanted: it is
          // the space after a just-typed `[ ]`.
          handleTextInput(view, from, to, text) {
            if (text !== " " || from !== to) return false;
            const $from = view.state.doc.resolve(from);
            if ($from.parent.type.name !== "paragraph" || $from.parent.content.size !== 0) return false;
            if ($from.depth < 2 || $from.node($from.depth - 1).type.name !== "taskItem") return false;
            return $from.index($from.depth - 1) === 0;
          },
        },
      }),
    ];
  },
});
