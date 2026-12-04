import { describe, expect, it } from "vitest";
import { listNumbers, nextTaskState, turnIntoContent, withTaskState } from "./turnInto";
import { parseTaskLine } from "./todoExtractor";

describe("turn into: task", () => {
  it("adds TODO to a plain block and keeps an existing state", () => {
    expect(turnIntoContent("buy milk", "task")).toBe("TODO buy milk");
    expect(turnIntoContent("DOING buy milk", "task")).toBe("DOING buy milk");
    expect(turnIntoContent("DONE buy milk", "task")).toBe("DONE buy milk");
  });
  it("turns a checkbox into a task, ticked into DONE", () => {
    expect(turnIntoContent("- [ ] buy milk", "task")).toBe("TODO buy milk");
    expect(turnIntoContent("- [x] buy milk", "task")).toBe("DONE buy milk");
  });
  it("only touches the first line", () => {
    expect(turnIntoContent("buy milk\nand eggs", "task")).toBe("TODO buy milk\nand eggs");
  });
  it("an empty block becomes an empty task", () => {
    expect(turnIntoContent("", "task")).toBe("TODO ");
  });
  it("is what the Tasks view counts as a task", () => {
    expect(parseTaskLine(turnIntoContent("buy milk", "task"))?.state).toBe("todo");
  });
});

describe("turn into: checkbox", () => {
  it("adds an empty box, keeps an existing one", () => {
    expect(turnIntoContent("buy milk", "checkbox")).toBe("- [ ] buy milk");
    expect(turnIntoContent("- [x] buy milk", "checkbox")).toBe("- [x] buy milk");
  });
  it("turns a task into a box, DONE ticked", () => {
    expect(turnIntoContent("TODO buy milk", "checkbox")).toBe("- [ ] buy milk");
    expect(turnIntoContent("DOING buy milk", "checkbox")).toBe("- [ ] buy milk");
    expect(turnIntoContent("DONE buy milk", "checkbox")).toBe("- [x] buy milk");
  });
  it("is a checkbox task line", () => {
    const t = parseTaskLine(turnIntoContent("buy milk", "checkbox"));
    expect(t?.kind).toBe("checkbox");
  });
});

describe("turn into: plain and numbered", () => {
  it("plain removes a task marker or a checkbox", () => {
    expect(turnIntoContent("TODO buy milk", "plain")).toBe("buy milk");
    expect(turnIntoContent("- [x] buy milk", "plain")).toBe("buy milk");
    expect(turnIntoContent("- \\[ \\] buy milk", "plain")).toBe("buy milk");
    expect(turnIntoContent("buy milk", "plain")).toBe("buy milk");
  });
  it("plain keeps an ordinary list or heading", () => {
    expect(turnIntoContent("- buy milk", "plain")).toBe("- buy milk");
    expect(turnIntoContent("# Groceries", "plain")).toBe("# Groceries");
  });
  it("numbered leaves the text alone (it is a property)", () => {
    expect(turnIntoContent("TODO buy milk", "numbered")).toBe("TODO buy milk");
  });
  it("does not mistake a word starting with TODO for a marker", () => {
    expect(turnIntoContent("TODOS are fun", "plain")).toBe("TODOS are fun");
    expect(turnIntoContent("TODOS are fun", "task")).toBe("TODO TODOS are fun");
  });
});

describe("Ctrl+Enter on a selection", () => {
  it("cycles none → TODO → DOING → DONE → none", () => {
    expect(nextTaskState("a")).toBe("TODO");
    expect(nextTaskState("TODO a")).toBe("DOING");
    expect(nextTaskState("DOING a")).toBe("DONE");
    expect(nextTaskState("DONE a")).toBeNull();
    expect(nextTaskState("- [ ] a")).toBe("DOING");
  });
  it("sets every block to that state", () => {
    expect(withTaskState("a", "DOING")).toBe("DOING a");
    expect(withTaskState("TODO a", "DONE")).toBe("DONE a");
    expect(withTaskState("- [ ] a", "DONE")).toBe("DONE a");
    expect(withTaskState("DONE a", null)).toBe("a");
  });
});

describe("list numbers", () => {
  const b = (id: string, parent_id: string | null = null) => ({ id, parent_id });
  it("counts consecutive numbered siblings", () => {
    const n = listNumbers([b("a"), b("b"), b("c")], new Set(["a", "b", "c"]));
    expect([...n.values()]).toEqual([1, 2, 3]);
  });
  it("children don't break their parent's count, and number on their own", () => {
    const blocks = [b("a"), b("a1", "a"), b("a2", "a"), b("b")];
    const n = listNumbers(blocks, new Set(["a", "a1", "a2", "b"]));
    expect(n.get("a")).toBe(1);
    expect(n.get("a1")).toBe(1);
    expect(n.get("a2")).toBe(2);
    expect(n.get("b")).toBe(2);
  });
  it("a plain sibling starts the count again", () => {
    const n = listNumbers([b("a"), b("x"), b("c")], new Set(["a", "c"]));
    expect(n.get("a")).toBe(1);
    expect(n.has("x")).toBe(false);
    expect(n.get("c")).toBe(1);
  });
});
