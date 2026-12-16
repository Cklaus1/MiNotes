import { describe, it, expect } from "vitest";
import { buildAutoTidyPlan } from "./keepAutoTidy";
import type { TidyNote } from "./keepAutoTidy";

describe("buildAutoTidyPlan", () => {
  it("detects duplicate pairs with Jaccard >= 0.65", () => {
    const notes: TidyNote[] = [
      { id: "1", title: "Grocery list", content: "milk eggs bread butter", tags: [] },
      { id: "2", title: "Grocery list", content: "milk eggs bread butter", tags: [] },
      { id: "3", title: "Unique idea", content: "quantum computing overview", tags: [] },
    ];
    const plan = buildAutoTidyPlan(notes);
    expect(plan.duplicates.length).toBeGreaterThanOrEqual(1);
    expect(plan.duplicates[0].score).toBeGreaterThanOrEqual(0.65);
  });

  it("finds topic clusters from shared tags", () => {
    const notes: TidyNote[] = [
      { id: "1", title: "A", content: "x", tags: ["work", "urgent"] },
      { id: "2", title: "B", content: "y", tags: ["work", "plans"] },
      { id: "3", title: "C", content: "z", tags: ["work"] },
      { id: "4", title: "D", content: "w", tags: ["personal"] },
    ];
    const plan = buildAutoTidyPlan(notes);
    const workCluster = plan.clusters.find((c) => c.topic === "work");
    expect(workCluster).toBeDefined();
    expect(workCluster!.notes.length).toBe(3);
  });

  it("identifies checklist candidates with 3+ plain lines", () => {
    const notes: TidyNote[] = [
      { id: "1", title: "Todo", content: "buy milk\nbuy eggs\nbuy bread", tags: [] },
      { id: "2", title: "Short", content: "just one line", tags: [] },
      { id: "3", title: "Already list", content: "- [ ] item1\n- [ ] item2\n- [ ] item3", tags: [] },
    ];
    const plan = buildAutoTidyPlan(notes);
    expect(plan.checklistCandidates.length).toBe(1);
    expect(plan.checklistCandidates[0].note.id).toBe("1");
    expect(plan.checklistCandidates[0].lines.length).toBe(3);
  });

  it("returns empty plan for empty input", () => {
    const plan = buildAutoTidyPlan([]);
    expect(plan.duplicates).toHaveLength(0);
    expect(plan.clusters).toHaveLength(0);
    expect(plan.checklistCandidates).toHaveLength(0);
  });
});
