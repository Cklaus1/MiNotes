/**
 * Auto-Tidy / AI de-duplication planner.
 * Pure functions — zero deps, zero side effects.
 */

export interface TidyNote {
  id: string;
  title: string;
  content: string;
  tags: string[];
}

export interface DuplicatePair {
  a: TidyNote;
  b: TidyNote;
  score: number;
}

export interface TopicCluster {
  topic: string;
  notes: TidyNote[];
}

export interface ChecklistCandidate {
  note: TidyNote;
  lines: string[];
}

export interface AutoTidyPlan {
  duplicates: DuplicatePair[];
  clusters: TopicCluster[];
  checklistCandidates: ChecklistCandidate[];
}

function tokenSet(text: string): Set<string> {
  return new Set(
    text.toLowerCase().split(/\W+/).filter((w) => w.length > 1),
  );
}

function jaccard(a: Set<string>, b: Set<string>): number {
  if (a.size === 0 && b.size === 0) return 0;
  let intersection = 0;
  for (const t of a) if (b.has(t)) intersection++;
  const union = a.size + b.size - intersection;
  return union === 0 ? 0 : intersection / union;
}

export function buildAutoTidyPlan(notes: TidyNote[]): AutoTidyPlan {
  // 1) Duplicate pairs (Jaccard >= 0.65 on title+content)
  const duplicates: DuplicatePair[] = [];
  for (let i = 0; i < notes.length; i++) {
    const ta = tokenSet(notes[i].title + " " + notes[i].content);
    for (let j = i + 1; j < notes.length; j++) {
      const tb = tokenSet(notes[j].title + " " + notes[j].content);
      const score = jaccard(ta, tb);
      if (score >= 0.65) {
        duplicates.push({ a: notes[i], b: notes[j], score });
      }
    }
  }

  // 2) Topic clusters by shared tags
  const tagMap = new Map<string, TidyNote[]>();
  for (const n of notes) {
    for (const tag of n.tags) {
      const list = tagMap.get(tag) ?? [];
      list.push(n);
      tagMap.set(tag, list);
    }
  }
  const clusters: TopicCluster[] = [];
  for (const [topic, members] of tagMap) {
    if (members.length >= 2) {
      clusters.push({ topic, notes: members });
    }
  }
  clusters.sort((a, b) => b.notes.length - a.notes.length);

  // 3) Checklist candidates: 3+ plain lines
  const checklistCandidates: ChecklistCandidate[] = [];
  for (const n of notes) {
    const lines = n.content
      .split(/\r?\n/)
      .map((l) => l.trim())
      .filter((l) => l.length > 0 && !l.startsWith("- [") && !l.startsWith("TODO"));
    if (lines.length >= 3) {
      checklistCandidates.push({ note: n, lines });
    }
  }

  return { duplicates, clusters, checklistCandidates };
}
