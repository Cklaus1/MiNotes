import { describe, expect, it } from "vitest";
import * as api from "./api";

describe("linked folders (mock backend contract)", () => {
  it("links multiple docs folders into one project with unambiguous titles and unlinks cleanly", async () => {
    const project = await api.createFolder("Interrelated Platform");

    const resA = await api.linkFolder("/repos/api/docs", project.id, "api-docs");
    const resB = await api.linkFolder("/repos/web/docs", project.id, "web-docs");

    expect(resA.folder.name).toBe("api-docs");
    expect(resA.folder.linked_path).toBe("/repos/api/docs");
    expect(resA.folder.linked_root_id).toBe(resA.folder.id);
    expect(resA.report.files_written).toBe(0);

    expect(resB.folder.name).toBe("web-docs");
    expect(resB.folder.linked_path).toBe("/repos/web/docs");
    expect(resB.folder.linked_root_id).toBe(resB.folder.id);

    // Rejects duplicate or overlapping disk paths.
    await expect(api.linkFolder("/repos/api/docs", project.id)).rejects.toThrow(/already linked/i);
    await expect(api.linkFolder("/repos/api/docs/guides", project.id)).rejects.toThrow(/overlaps/i);

    const tree = await api.getFolderTree();
    const projNode = tree.folders.find(f => f.id === project.id);
    expect(projNode).toBeDefined();
    expect(projNode!.children.map(c => c.name)).toEqual(["api-docs", "web-docs"]);

    const readmeA = projNode!.children[0].pages.find(p => p.title === "api-docs/README");
    const readmeB = projNode!.children[1].pages.find(p => p.title === "web-docs/README");
    expect(readmeA).toBeDefined();
    expect(readmeB).toBeDefined();

    // Linked file path resolves to the exact disk file; regular pages return null.
    expect(await api.getLinkedFilePath(readmeA!.id)).toBe("/repos/api/docs/README.md");
    const regular = await api.createPage("Standalone Regular Note");
    expect(await api.getLinkedFilePath(regular.id)).toBeNull();

    // Listed & resyncable.
    const listed = await api.listLinkedFolders();
    expect(listed.some(l => l.folder_id === resA.folder.id)).toBe(true);
    expect(listed.some(l => l.folder_id === resB.folder.id)).toBe(true);

    const syncRep = await api.syncLinkedFolder(resA.folder.id);
    expect(syncRep.files_written).toBe(0);

    // Unlinking removes the folder and its indexed pages from MiNotes.
    const removed = await api.unlinkFolder(resA.folder.id);
    expect(removed).toBe(1);
    expect(await api.getLinkedFilePath(readmeA!.id)).toBeNull();

    const after = await api.listLinkedFolders();
    expect(after.some(l => l.folder_id === resA.folder.id)).toBe(false);
    expect(after.some(l => l.folder_id === resB.folder.id)).toBe(true);

    // Clean up second linked folder & project.
    await api.unlinkFolder(resB.folder.id);
    await api.deleteFolder(project.id);
  });
});
