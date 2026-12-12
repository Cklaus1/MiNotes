// Blocks shown as a card instead of an editor: a whiteboard (`{{whiteboard:<id>}}`)
// and a link preview (`{{link-preview:<url>}}`). They can't hold a caret, so the
// page treats them specially: Enter on the selected card starts a new block after
// it, and Backspace never merges text into one (that would break the card).
import { WHITEBOARD_REGEX } from "./whiteboardUtils";

const LINK_PREVIEW_REGEX = /^\{\{link-preview:(https?:\/\/[^}]+)\}\}$/;

export function isCardBlock(content: string): boolean {
  return WHITEBOARD_REGEX.test(content) || LINK_PREVIEW_REGEX.test(content);
}

/** No content at all (not even a list / task marker). */
export function isEmptyContent(content: string): boolean {
  return content.trim() === "";
}
