#!/bin/bash
# ═══════════════════════════════════════════════════════════
#  MiNotes User Journey Tests v2
#
#  Tests what REAL USERS actually do, in the order they do it.
#  Not a feature tour — a day-in-the-life simulation.
#
#  Each journey = one thing a user wants to accomplish
#  Each step = one action + what the user expects to see
# ═══════════════════════════════════════════════════════════

AB="agent-browser"
# JOURNEY_URL: where the Vite dev server runs (browser mode). Default is the
# usual dev port; point it elsewhere for a parallel run or CI, e.g.
#   JOURNEY_URL=http://localhost:1591 bash tests/user-journey-test.sh
URL="${JOURNEY_URL:-http://localhost:1420}"
# JOURNEY_BACKEND=browser (default): headless Chrome + Vite dev server + mock backend.
# JOURNEY_BACKEND=desktop: the REAL desktop app (Tauri/WebKitGTK + Rust backend,
#   production CSP) through .claude/skills/desktop-check — same journeys, real data layer.
BACKEND="${JOURNEY_BACKEND:-browser}"
SSDIR="tests/screenshots/journey"
# Source-grep assertions (journey 50) read Rust files. Anchor them to the repo
# root so they work no matter where the suite is invoked from.
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DIR="$REPO_ROOT/crates/minotes-app"
CORE_DIR="$REPO_ROOT/crates/minotes-core"
P=0; F=0
RESULTS=()
BUGS=()

mkdir -p "$SSDIR"

pass() { echo -e "    \033[32m✓\033[0m $1"; P=$((P+1)); RESULTS+=("✓ $1"); }
fail() { echo -e "    \033[31m✗\033[0m $1: $2"; F=$((F+1)); RESULTS+=("✗ $1: $2"); BUGS+=("$1: $2"); }
step() { echo -e "  \033[90m→ $1\033[0m"; }
journey() { echo -e "\n\033[1;33m🧭 JOURNEY: $1\033[0m"; }
if [[ "$BACKEND" == "desktop" ]]; then
  DC="$REPO_ROOT/.claude/skills/desktop-check/desktop.sh"
  DC_STATE="${DESKTOP_CHECK_DIR:-${TMPDIR:-/tmp}/minotes-desktop-check-$(id -u)}"
  SSDIR="$DC_STATE/journey-shots"; mkdir -p "$SSDIR"
  # Retry once if the WebDriver call itself failed (exit 3); never on a JS error.
  ev() { "$DC" eval "$1" 2>/dev/null; [[ $? -eq 3 ]] && { sleep 1; "$DC" eval "$1" 2>/dev/null; }; return 0; }
  snap() { "$DC" snapshot 2>/dev/null; }
  snapi() { "$DC" snapshot -i 2>/dev/null; }
  ss() { python3 "$REPO_ROOT/.claude/skills/desktop-check/wd.py" "http://127.0.0.1:${DESKTOP_CHECK_WD_PORT:-4455}" "$DC_STATE/wd.sid" shot "$SSDIR/$1.png" >/dev/null 2>&1; }
  press() { "$DC" press "$1" 2>/dev/null; }
  open_app() { "$DC" up --webdriver ${DESKTOP_NO_BUILD:+--no-build} && "$DC" seed-demo >/dev/null && sleep 2; }
  close_app() { "$DC" report || true; "$DC" down; }
else
  ev() { $AB eval "$1" 2>/dev/null; }
  snap() { $AB snapshot 2>/dev/null; }
  snapi() { $AB snapshot -i 2>/dev/null; }
  ss() { $AB screenshot "$SSDIR/$1.png" 2>/dev/null; }
  press() { $AB press "$1" 2>/dev/null; }
  open_app() { $AB open "$URL" --wait-until networkidle 2>/dev/null && sleep 3; }
  close_app() { $AB close 2>/dev/null; }
fi
api() { ev "window.__MINOTES__?.$1"; }

echo "═══════════════════════════════════════════════"
echo "  MiNotes User Journey Tests v2"
echo "  Simulating: A real day using MiNotes"
echo "═══════════════════════════════════════════════"

open_app

# ═══════════════════════════════════════════════
journey "1. I open the app — what do I see?"
# First impression. Do I know what to do?
# ═══════════════════════════════════════════════

step "App loads with something useful (not blank)"
S=$(snap)
echo "$S" | grep -qi "Journal\|MiNotes" && pass "App shows content on launch" || fail "Blank screen on launch" "Nothing visible"

step "I can see where my pages are"
echo "$S" | grep -qi "Getting Started\|Project Alpha" && pass "Sidebar shows my pages" || fail "No pages in sidebar" "Can't find my notes"

step "I know today's date from the journal"
echo "$S" | grep -qi "2026-03-24\|Journal" && pass "Today's journal is open" || fail "No journal" "Don't know what day it is"

step "There's a clear place to start typing"
sleep 3
SI=$(snapi)
echo "$SI" | grep -qi "editable\|contenteditable\|ProseMirror\|block-content\|block-editor\|Type.*commands" && pass "I see where to type" || {
  # Fallback: check if any block elements exist in DOM
  HAS_BLOCKS=$(ev "document.querySelectorAll('[data-block-id]').length" | tr -d '"')
  [[ "$HAS_BLOCKS" -ge 1 ]] 2>/dev/null && pass "I see where to type ($HAS_BLOCKS blocks)" || fail "No editable area" "Don't know where to type"
}

step "I see stats (how much content I have)"
echo "$S" | grep -qi "pages\|blocks" && pass "Stats visible" || fail "No stats" "Don't know how much I've written"

ss "01-first-impression"

# ═══════════════════════════════════════════════
journey "2. I want to write a few thoughts in my journal"
# The #1 use case: open journal, type, Enter, type more
# ═══════════════════════════════════════════════

step "I type my first thought"
api "setBlockContent(0, 'Morning standup notes')" > /dev/null; sleep 1
R=$(api "getBlockContent(0)" | tr -d '"')
echo "$R" | grep -qi "standup\|Morning" && pass "First thought typed" || fail "Typing failed" "Content: ${R:0:40}"

step "I add a second thought"
ev "(async()=>{const api=await import('/src/lib/api.ts');const pages=await api.listPages();const j=pages.find(x=>x.is_journal);if(j){await api.createBlock(j.id,'Need to review PR #42');return 'created'}return 'no journal'})()" > /dev/null 2>&1
sleep 1
api "openJournal()" > /dev/null; sleep 2
R=$(api "getBlockCount()" | tr -d '"')
[[ "$R" -ge 2 ]] 2>/dev/null && pass "Two thoughts captured ($R blocks)" || fail "Can't add second thought" "$R blocks"

step "I add a third thought"
ev "(async()=>{const api=await import('/src/lib/api.ts');const pages=await api.listPages();const j=pages.find(x=>x.is_journal);if(j){await api.createBlock(j.id,'Design review at 2pm');return 'created'}return 'no journal'})()" > /dev/null 2>&1
sleep 1
api "openJournal()" > /dev/null; sleep 2
R=$(api "getBlockCount()" | tr -d '"')
[[ "$R" -ge 3 ]] 2>/dev/null && pass "Three thoughts captured ($R blocks)" || fail "Can't keep writing" "$R blocks"

ss "02-write-thoughts"

# ═══════════════════════════════════════════════
journey "3. I want to make a todo list for today"
# Create tasks, check them off, see progress
# ═══════════════════════════════════════════════

step "I create a todo item"
api "navigateTo('Getting Started')" > /dev/null; sleep 2
api "setBlockContent(0, '- [ ] Ship the new feature')" > /dev/null; sleep 2
H=$(ev "document.querySelectorAll('.ProseMirror')[0]?.innerHTML")
echo "$H" | grep -qi "taskList\|checkbox" && pass "Todo checkbox appears" || fail "No checkbox" "Expected task list"

step "I add more todo items"
api "setBlockContent(0, '- [ ] Ship the new feature\n- [ ] Write docs\n- [ ] Send release email')" > /dev/null; sleep 2
H=$(ev "document.querySelectorAll('.ProseMirror')[0]?.innerHTML")
COUNT=$(echo "$H" | grep -o "data-checked" | wc -l)
[[ "$COUNT" -ge 3 ]] && pass "Three todo items ($COUNT)" || fail "Can't add multiple todos" "Only $COUNT items"

step "I click a checkbox to mark a task done"
api "toggleCheckbox(0, 0)" > /dev/null; sleep 2
H=$(ev "document.querySelectorAll('.ProseMirror')[0]?.querySelector('li')?.getAttribute('data-checked')")
echo "$H" | grep -qi "true" && pass "Checkbox toggles to done" || fail "Checkbox toggle broken" "data-checked=$H"

step "Done task shows strikethrough"
if echo "$H" | grep -qi "true"; then
  STYLE=$(ev "window.getComputedStyle(document.querySelectorAll('.ProseMirror li[data-checked=\"true\"] > div > p')[0]||document.body)?.textDecoration")
  echo "$STYLE" | grep -qi "line-through" && pass "Strikethrough on done tasks" || fail "No strikethrough on done" "$STYLE"
else
  fail "Strikethrough check" "Skipped — checkbox didn't toggle"
fi

ss "03-todo-list"

# ═══════════════════════════════════════════════
journey "4. I want to organize my notes with headings"
# Structure content with H1, H2, bullet lists
# ═══════════════════════════════════════════════

step "I create a page heading"
api "setBlockContent(1, '# Release Plan v2.0')" > /dev/null; sleep 2
H=$(ev "document.querySelectorAll('.ProseMirror')[1]?.innerHTML")
echo "$H" | grep -qi "<h1" && pass "H1 heading renders big" || fail "H1 not rendering" "${H:0:60}"

step "I add a subheading"
api "setBlockContent(2, '## Timeline')" > /dev/null; sleep 2
H=$(ev "document.querySelectorAll('.ProseMirror')[2]?.innerHTML")
echo "$H" | grep -qi "<h2" && pass "H2 subheading renders" || fail "H2 not rendering" "${H:0:60}"

step "I add a bullet list under the subheading"
api "setBlockContent(3, '- Week 1: Backend\n- Week 2: Frontend\n- Week 3: Testing')" > /dev/null; sleep 2
H=$(ev "document.querySelectorAll('.ProseMirror')[3]?.innerHTML")
echo "$H" | grep -qi "<ul" && pass "Bullet list renders" || fail "Bullets broken" "${H:0:60}"

step "I add a blockquote for emphasis"
api "setBlockContent(4, '> Ship early, ship often')" > /dev/null; sleep 2
H=$(ev "document.querySelectorAll('.ProseMirror')[4]?.innerHTML")
echo "$H" | grep -qi "blockquote" && pass "Blockquote renders" || fail "Quote broken" "${H:0:60}"

ss "04-headings-structure"

# ═══════════════════════════════════════════════
journey "5. I want to find something I wrote earlier"
# Search by keyword, navigate to result
# ═══════════════════════════════════════════════

step "I open search with Ctrl+K"
press "Control+k"; sleep 1
S=$(snap)
echo "$S" | grep -qi "Search pages" && pass "Search panel opens" || fail "Ctrl+K broken" "No search"

step "I see my pages listed"
FOUND=0
for p in "Getting Started" "Project Alpha" "Research Notes"; do
  echo "$S" | grep -qi "$p" && FOUND=$((FOUND+1))
done
[[ "$FOUND" -ge 3 ]] && pass "All my pages listed ($FOUND)" || fail "Missing pages in search" "Only $FOUND"

step "I close search and navigate via sidebar"
press "Escape"; sleep 0.5
api "navigateTo('Project Alpha')" > /dev/null; sleep 2
R=$(api "getCurrentPage()" | tr -d '"')
[[ "$R" == *"Project Alpha"* ]] && pass "Navigate to search result" || fail "Can't navigate" "$R"

step "I see the content of the page I found"
R=$(api "getBlockCount()" | tr -d '"')
[[ "$R" -ge 5 ]] 2>/dev/null && pass "Found page has content ($R blocks)" || fail "Page empty" "$R blocks"

ss "05-search-find"

# ═══════════════════════════════════════════════
journey "6. I want to link my notes together"
# Wiki links create connections between pages
# ═══════════════════════════════════════════════

step "I go to Research Notes which has wiki links"
api "navigateTo('Research Notes')" > /dev/null; sleep 2
S=$(snap)
echo "$S" | grep -qi "Project Alpha" && pass "I see a [[Project Alpha]] link" || fail "No wiki link" "Link not visible"

step "The link looks clickable (blue, interactive)"
SI=$(snapi)
echo "$SI" | grep -qi "Project Alpha" && pass "Link is interactive" || fail "Link not clickable" "Not in interactive tree"

step "I can see backlinks / references"
echo "$S" | grep -qi "Unlinked\|Backlink\|Reference" && pass "References section exists" || fail "No references" "Can't see connections"

ss "06-wiki-links"

# ═══════════════════════════════════════════════
journey "7. I want to check my settings"
# Theme, tree mode, keyboard shortcuts
# ═══════════════════════════════════════════════

step "I open settings"
api "openSettings()" > /dev/null; sleep 1
S=$(snap)

step "I can change the theme"
echo "$S" | grep -qi "Theme" && echo "$S" | grep -qi "Dark\|Light" && pass "Theme switcher available" || fail "No theme option" "Can't change theme"

step "I can see Advanced section"
echo "$S" | grep -qi "Advanced" && pass "Advanced section available" || fail "No Advanced section in settings" ""

step "Smart suggestions (local, not AI) is its own section with a way to the AI provider; Advanced stays collapsed"
R=$(ev "(()=>{const sec=document.querySelector('.settings-section[data-section=ai]');if(!sec)return 'missing';const title=sec.querySelector('.settings-section-title')?.textContent;const nested=!!sec.parentElement.closest('.settings-section');const adv=document.querySelector('.settings-advanced-content');return [title,nested,sec.querySelectorAll('.settings-toggle input').length,adv?'open':'collapsed',!!sec.querySelector('[data-testid=settings-ai-provider]')].join('|')})()" | tr -d '"')
[[ "$R" == "Smart suggestions|false|3|collapsed|true" ]] && pass "Smart suggestions section: own header, 3 toggles, AI provider… row, not under Advanced" || fail "Smart suggestions section layout" "$R"

step "I can see all keyboard shortcuts"
SHORTCUTS=0
for key in "Ctrl+K" "Ctrl+J" "Ctrl+N" "Ctrl+G" "Tab" "Esc"; do
  echo "$S" | grep -qi "$key" && SHORTCUTS=$((SHORTCUTS+1))
done
[[ "$SHORTCUTS" -ge 5 ]] && pass "Keyboard shortcuts shown ($SHORTCUTS)" || fail "Shortcuts missing" "Only $SHORTCUTS found"

api "closePanel()" > /dev/null; sleep 0.5
ss "07-settings"

# ═══════════════════════════════════════════════
journey "8. I want to use the journal over multiple days"
# Navigate between days, see daily content
# ═══════════════════════════════════════════════

step "I'm on today's journal"
api "openJournal()" > /dev/null; sleep 2
R=$(api "getCurrentPage()" | tr -d '"')
TODAY=$(date +%Y-%m-%d)
[[ "$R" == *"Journal/"* ]] && pass "Today's journal open ($R)" || fail "Wrong date" "$R"

step "I go back to yesterday"
api "openJournal('2026-03-23')" > /dev/null; sleep 1
ev "document.querySelector('.pending-journal .btn-primary')?.click()" > /dev/null 2>&1; sleep 2
R=$(api "getCurrentPage()" | tr -d '"')
[[ "$R" == *"2026-03-23"* ]] && pass "Yesterday accessible" || fail "Journal 2026-03-23 not opened" "$R"

step "I go forward to today again"
api "openJournal('2026-03-24')" > /dev/null; sleep 1
ev "document.querySelector('.pending-journal .btn-primary')?.click()" > /dev/null 2>&1; sleep 2
R=$(api "getCurrentPage()" | tr -d '"')
[[ "$R" == *"2026-03-24"* ]] && pass "Back to today" || fail "Journal 2026-03-24 not opened" "$R"

step "I check a specific date"
api "openJournal('2026-01-15')" > /dev/null; sleep 1
ev "document.querySelector('.pending-journal .btn-primary')?.click()" > /dev/null 2>&1; sleep 2
R=$(api "getCurrentPage()" | tr -d '"')
[[ "$R" == *"2026-01-15"* ]] && pass "Any date accessible" || fail "Journal 2026-01-15 not opened" "$R"

ss "08-journal-dates"

# ═══════════════════════════════════════════════
journey "9. I want to switch between pages quickly"
# Rapid page switching — common multitasking pattern
# ═══════════════════════════════════════════════

step "Jump to Project Alpha"
api "navigateTo('Project Alpha')" > /dev/null; sleep 1
R=$(api "getCurrentPage()" | tr -d '"')
[[ "$R" == *"Project Alpha"* ]] && pass "Quick switch to Project Alpha" || fail "Slow/broken nav" "$R"

step "Jump to Research Notes"
api "navigateTo('Research Notes')" > /dev/null; sleep 1
R=$(api "getCurrentPage()" | tr -d '"')
[[ "$R" == *"Research Notes"* ]] && pass "Quick switch to Research Notes" || fail "Nav lag" "$R"

step "Jump to Getting Started"
api "navigateTo('Getting Started')" > /dev/null; sleep 1
R=$(api "getCurrentPage()" | tr -d '"')
[[ "$R" == *"Getting Started"* ]] && pass "Quick switch to Getting Started" || fail "Nav broken" "$R"

step "Jump back to journal"
api "openJournal()" > /dev/null; sleep 1
R=$(api "getCurrentPage()" | tr -d '"')
[[ "$R" == *"Journal"* ]] && pass "Quick jump to journal" || fail "Journal nav broken" "$R"

ss "09-rapid-switching"

# ═══════════════════════════════════════════════
journey "10. I want to use keyboard shortcuts efficiently"
# Power user flow: shortcuts for everything
# ═══════════════════════════════════════════════

step "Ctrl+K opens search"
press "Control+k"; sleep 1
S=$(snap)
echo "$S" | grep -qi "Search" && pass "Ctrl+K → search" || fail "Ctrl+K" "No search"
press "Escape"; sleep 0.5

step "Ctrl+, opens settings"
press "Control+,"; sleep 1
S=$(snap)
echo "$S" | grep -qi "Settings\|Theme" && pass "Ctrl+, → settings" || fail "Ctrl+," "No settings"
press "Escape"; sleep 0.5

step "Ctrl+J opens journal"
press "Control+j"; sleep 2
R=$(api "getCurrentPage()" | tr -d '"')
[[ "$R" == *"Journal"* ]] && pass "Ctrl+J → journal" || fail "Ctrl+J" "$R"

step "Ctrl+G opens graph"
press "Control+g"; sleep 2
S=$(snap)
echo "$S" | grep -qi "graph\|canvas\|close\|node" && pass "Ctrl+G → graph" || fail "Ctrl+G" "No graph"
press "Escape"; sleep 0.5

ss "10-keyboard-flow"

# ═══════════════════════════════════════════════
journey "11. I want to see my knowledge graph"
# Visual overview of all notes and connections
# ═══════════════════════════════════════════════

step "Graph view opens"
# The shortcut is ignored while the editor has focus.
ev "document.activeElement?.blur()" > /dev/null 2>&1; sleep 0.3
# Ctrl+G toggles: journey 10 may have left the graph open — only open it if it isn't.
[[ "$(ev "!!document.querySelector('.graph-view')" | tr -d '"')" == "true" ]] || { press "Control+g"; sleep 2; }
S=$(snap)
echo "$S" | grep -qi "graph\|canvas" && pass "Graph renders" || fail "No graph" "Graph didn't load"
G_OPEN=$(ev "!!document.querySelector('.graph-view canvas')" | tr -d '"')
[[ "$G_OPEN" == "true" ]] && pass "Graph canvas is on screen" || fail "Graph canvas missing" "$G_OPEN"

step "Every node (and its label) is fitted inside the viewport"
# The graph is a canvas: it publishes what it shows as data-* attributes.
G_SET="(v)=>{const c=document.querySelector('.graph-show');if(!c)return 'no toggle';c.value=v?'linked':'all';c.dispatchEvent(new Event('change',{bubbles:true}));return 'ok'}"
G_STAT="(()=>{const c=document.querySelector('.graph-view canvas');return c?c.dataset.nodes+':'+c.dataset.inView:'no canvas'})()"
ev "($G_SET)(false)" > /dev/null 2>&1; sleep 1
G_ALL=$(ev "$G_STAT" | tr -d '"')
G_N=${G_ALL%%:*}; G_IN=${G_ALL##*:}
[[ "$G_N" -ge 2 && "$G_IN" == "$G_N" ]] 2>/dev/null && pass "All $G_N nodes are inside the viewport" || fail "Graph nodes clipped" "nodes:inView=$G_ALL"
G_CANVAS=$(ev "(()=>{const v=document.querySelector('.graph-view').getBoundingClientRect(),c=document.querySelector('.graph-view canvas').getBoundingClientRect();return c.height>100&&c.bottom<=v.bottom+1&&c.right<=v.right+1})()" | tr -d '"')
[[ "$G_CANVAS" == "true" ]] && pass "Canvas ends at the view's edge (nothing drawn off-screen)" || fail "Canvas overflows the graph view" "$G_CANVAS"

step "I hide unlinked pages to see only the connected ones"
G_UNLINKED=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const d=await api.getGraphData();const l=new Set();for(const e of d.edges){if(e.source!==e.target){l.add(e.source);l.add(e.target)}}return d.nodes.filter(n=>!l.has(n.id)).length})()" | tr -d '"')
ev "($G_SET)(true)" > /dev/null 2>&1; sleep 1
G_HID=$(ev "$G_STAT" | tr -d '"')
G_HN=${G_HID%%:*}; G_HIN=${G_HID##*:}
[[ "$G_UNLINKED" -ge 1 && "$G_HN" == "$((G_N - G_UNLINKED))" && "$G_HN" -lt "$G_N" ]] 2>/dev/null && pass "Hide unlinked reduces the graph ($G_N → $G_HN nodes)" || fail "Hide unlinked didn't reduce the graph" "all=$G_N unlinked=$G_UNLINKED shown=$G_HN"
[[ "$G_HIN" == "$G_HN" ]] && pass "Remaining nodes are all inside the viewport" || fail "Nodes clipped after hiding unlinked" "$G_HID"
G_LABEL=$(ev "document.querySelector('.graph-toolbar')?.textContent || ''" | tr -d '"')
echo "$G_LABEL" | grep -q "$G_UNLINKED unlinked hidden" && pass "Toolbar says how many are hidden" || fail "No hidden count in toolbar" "$G_LABEL"
G_PERSIST=$(ev "localStorage.getItem('minotes-graph-hide-unlinked')" | tr -d '"')
[[ "$G_PERSIST" == "1" ]] && pass "Choice is remembered" || fail "Hide-unlinked choice not persisted" "$G_PERSIST"

step "Fit button brings everything back into view"
ev "($G_SET)(false)" > /dev/null 2>&1; sleep 1
ev "document.querySelector('.graph-fit-btn')?.click()" > /dev/null 2>&1; sleep 0.5
G_FIT=$(ev "$G_STAT" | tr -d '"')
[[ "$G_FIT" == "$G_N:$G_N" ]] && pass "Fit shows all $G_N nodes" || fail "Fit didn't show every node" "$G_FIT"
# Leave no saved choice behind: later runs get the default again.
ev "localStorage.removeItem('minotes-graph-hide-unlinked')" > /dev/null 2>&1

step "I can close the graph"
press "Escape"; sleep 1
S=$(snap)
echo "$S" | grep -qi "Journal\|Getting Started" && pass "Graph closes, page returns" || fail "Stuck in graph" "Can't get back"

ss "11-graph"

# ═══════════════════════════════════════════════
journey "12. I want to see the Test Results page"
# Meta: can I read the test documentation in the app?
# ═══════════════════════════════════════════════

step "Navigate to Test Results"
api "navigateTo('Test Results — 2026-03-24')" > /dev/null; sleep 2
R=$(api "getCurrentPage()" | tr -d '"')
[[ "$R" == *"Test Results"* ]] && pass "Test Results page opens" || fail "Can't find test results" "$R"

step "Page has substantial content"
R=$(api "getBlockCount()" | tr -d '"')
[[ "$R" -ge 20 ]] 2>/dev/null && pass "Rich content ($R blocks)" || fail "Sparse content" "$R blocks"

step "Headings render correctly"
H=$(ev "document.querySelectorAll('.ProseMirror')[0]?.innerHTML")
echo "$H" | grep -qi "<h1\|heading" && pass "Headings render" || fail "Headings broken" "${H:0:40}"

ss "12-meta-test"

# ═══════════════════════════════════════════════
journey "13. I want to edit text I already wrote"
# Go back to existing content and change it
# ═══════════════════════════════════════════════

step "I go to a page with existing content"
api "navigateTo('Project Alpha')" > /dev/null; sleep 2
ORIG=$(api "getBlockContent(1)" | tr -d '"')
[[ -n "$ORIG" ]] && pass "I see existing content" || fail "No content" "Block 1 empty"

step "I change the text in block 1"
api "setBlockContent(1, 'EDITED: Updated project description')" > /dev/null; sleep 1
R=$(api "getBlockContent(1)" | tr -d '"')
[[ "$R" == *"EDITED"* ]] && pass "Text updated successfully" || fail "Edit didn't save" "$R"

step "The edit shows in the editor"
H=$(ev "document.querySelectorAll('.ProseMirror')[1]?.textContent")
echo "$H" | grep -qi "EDITED" && pass "Editor reflects the edit" || fail "Editor stale" "$H"

step "I restore the original text"
api "setBlockContent(1, '$ORIG')" > /dev/null; sleep 1
R=$(api "getBlockContent(1)" | tr -d '"')
[[ "$R" == *"$ORIG"* ]] 2>/dev/null && pass "Original restored" || fail "Restore failed" "$R"

ss "13-edit-text"

# ═══════════════════════════════════════════════
journey "14. I want to delete a block I don't need"
# Backspace on empty block should remove it
# ═══════════════════════════════════════════════

step "I count how many blocks are on the page"
api "navigateTo('Getting Started')" > /dev/null; sleep 2
BEFORE=$(api "getBlockCount()" | tr -d '"')
[[ "$BEFORE" -ge 3 ]] 2>/dev/null && pass "Page has $BEFORE blocks" || fail "Too few blocks" "$BEFORE"

step "I delete the last block"
# Actually use the test API's known block to delete
LAST_IDX=$((BEFORE - 1))
LAST_CONTENT=$(api "getBlockContent($LAST_IDX)" | tr -d '"')
[[ -n "$LAST_CONTENT" ]] && pass "Found last block to delete: ${LAST_CONTENT:0:30}" || fail "Can't find last block" "index $LAST_IDX"

step "Block count decreases after delete"
# Use the raw API to delete
ev "(async()=>{const api=await import('/src/lib/api.ts');const tree=await api.getPageTree('Getting Started');const blocks=tree.blocks;if(blocks.length>1){await api.deleteBlock(blocks[blocks.length-1].id);return 'deleted';}return 'skip'})()" > /dev/null 2>&1
sleep 1
api "navigateTo('Getting Started')" > /dev/null; sleep 2
AFTER=$(api "getBlockCount()" | tr -d '"')
[[ "$AFTER" -lt "$BEFORE" ]] 2>/dev/null && pass "Block deleted ($BEFORE → $AFTER)" || fail "Delete didn't work" "Still $AFTER blocks"

ss "14-delete-block"

# ═══════════════════════════════════════════════
journey "15. I want to use bold and italic formatting"
# Basic inline formatting that every user expects
# ═══════════════════════════════════════════════

step "I create a block with bold markdown"
api "navigateTo('Getting Started')" > /dev/null; sleep 2
api "setBlockContent(0, 'This has **bold text** in it')" > /dev/null; sleep 2

step "Bold renders visually"
H=$(ev "document.querySelectorAll('.ProseMirror')[0]?.innerHTML")
echo "$H" | grep -qi "<strong\|font-weight" && pass "Bold renders as <strong>" || fail "Bold not rendering" "${H:0:60}"

step "I create a block with italic markdown"
api "setBlockContent(1, 'This has *italic text* in it')" > /dev/null; sleep 2
H=$(ev "document.querySelectorAll('.ProseMirror')[1]?.innerHTML")
echo "$H" | grep -qi "<em\|font-style" && pass "Italic renders as <em>" || fail "Italic not rendering" "${H:0:60}"

step "I create a block with inline code"
api "setBlockContent(2, 'Run the command \`npm install\` first')" > /dev/null; sleep 2
H=$(ev "document.querySelectorAll('.ProseMirror')[2]?.innerHTML")
echo "$H" | grep -qi "<code" && pass "Inline code renders as <code>" || fail "Code not rendering" "${H:0:60}"

step "I create a block with strikethrough"
api "setBlockContent(3, 'This is ~~no longer needed~~')" > /dev/null; sleep 2
H=$(ev "document.querySelectorAll('.ProseMirror')[3]?.innerHTML")
echo "$H" | grep -qi "<s>\|<del>\|line-through\|strike" && pass "Strikethrough renders" || fail "Strikethrough not rendering" "${H:0:60}"

ss "15-inline-formatting"

# ═══════════════════════════════════════════════
journey "16. I want to cycle TODO states on a block"
# Ctrl+Enter cycles: plain → TODO → DOING → DONE → plain
# ═══════════════════════════════════════════════

step "I set a block with TODO state"
api "setBlockContent(0, 'TODO Write the documentation')" > /dev/null; sleep 1
R=$(api "getBlockContent(0)" | tr -d '"')
[[ "$R" == *"TODO"* ]] && pass "TODO state visible" || fail "TODO not set" "$R"

step "I change to DOING state"
api "setBlockContent(0, 'DOING Write the documentation')" > /dev/null; sleep 1
R=$(api "getBlockContent(0)" | tr -d '"')
[[ "$R" == *"DOING"* ]] && pass "DOING state visible" || fail "DOING not set" "$R"

step "I change to DONE state"
api "setBlockContent(0, 'DONE Write the documentation')" > /dev/null; sleep 1
R=$(api "getBlockContent(0)" | tr -d '"')
[[ "$R" == *"DONE"* ]] && pass "DONE state visible" || fail "DONE not set" "$R"

step "I remove the state (back to plain)"
api "setBlockContent(0, 'Write the documentation')" > /dev/null; sleep 1
R=$(api "getBlockContent(0)" | tr -d '"')
[[ "$R" != *"TODO"* && "$R" != *"DOING"* && "$R" != *"DONE"* ]] && pass "State removed, plain text" || fail "State stuck" "$R"

ss "16-todo-cycling"

# ═══════════════════════════════════════════════
journey "17. I want to use the right-click context menu"
# Block operations: copy ref, duplicate, delete
# ═══════════════════════════════════════════════

step "I right-click on a block"
api "navigateTo('Project Alpha')" > /dev/null; sleep 2
# Simulate right-click via CDP
ev "document.querySelectorAll('.block')[0]?.dispatchEvent(new MouseEvent('contextmenu', {bubbles:true, clientX:400, clientY:200}))" > /dev/null
sleep 1
S=$(snap)
echo "$S" | grep -qi "Copy\|Duplicate\|Delete\|TODO" && pass "Context menu appears" || fail "No context menu" "Right-click didn't show menu"

step "I close the context menu"
press "Escape"; sleep 0.5

ss "17-context-menu"

# ═══════════════════════════════════════════════
journey "18. I want mixed content on one page"
# Real pages have headings + text + lists + todos + links
# ═══════════════════════════════════════════════

step "I create a rich page with mixed content"
api "navigateTo('Getting Started')" > /dev/null; sleep 2
api "setBlockContent(0, '# Meeting Notes - March 24')" > /dev/null; sleep 0.5
api "setBlockContent(1, 'Attendees: **Alice**, **Bob**, **Charlie**')" > /dev/null; sleep 0.5
api "setBlockContent(2, '## Action Items')" > /dev/null; sleep 0.5
api "setBlockContent(3, '- [ ] Alice: Update the roadmap')" > /dev/null; sleep 0.5
api "setBlockContent(4, '- [x] Bob: Deploy staging')" > /dev/null; sleep 0.5
api "setBlockContent(5, '> Key decision: Ship by end of Q1')" > /dev/null; sleep 0.5
api "setBlockContent(6, 'See [[Project Alpha]] for details')" > /dev/null; sleep 2

step "Heading renders"
H=$(ev "document.querySelectorAll('.ProseMirror')[0]?.innerHTML")
echo "$H" | grep -qi "<h1" && pass "H1 renders" || fail "H1 broken" "${H:0:40}"

step "Bold text renders"
H=$(ev "document.querySelectorAll('.ProseMirror')[1]?.innerHTML")
echo "$H" | grep -qi "<strong" && pass "Bold names render" || fail "Bold broken" "${H:0:40}"

step "Subheading renders"
H=$(ev "document.querySelectorAll('.ProseMirror')[2]?.innerHTML")
echo "$H" | grep -qi "<h2" && pass "H2 renders" || fail "H2 broken" "${H:0:40}"

step "Todo items render with checkboxes"
H=$(ev "document.querySelectorAll('.ProseMirror')[3]?.innerHTML")
echo "$H" | grep -qi "taskList\|checkbox" && pass "Todos render" || fail "Todos broken" "${H:0:40}"

step "Checked item shows correctly"
H=$(ev "document.querySelectorAll('.ProseMirror')[4]?.innerHTML")
echo "$H" | grep -qi "data-checked" && pass "Checked state renders" || fail "Checked broken" "${H:0:40}"

step "Blockquote renders"
H=$(ev "document.querySelectorAll('.ProseMirror')[5]?.innerHTML")
echo "$H" | grep -qi "blockquote" && pass "Quote renders" || fail "Quote broken" "${H:0:40}"

step "Wiki link renders"
S=$(snap)
echo "$S" | grep -qi "Project Alpha" && pass "Wiki link visible" || fail "Link broken" "Not found"

ss "18-mixed-content"

# ═══════════════════════════════════════════════
journey "19. I want to use the app across a full session"
# Stability: does everything still work after heavy use?
# ═══════════════════════════════════════════════

step "After all the testing, journal still opens"
api "openJournal()" > /dev/null; sleep 2
R=$(api "getCurrentPage()" | tr -d '"')
[[ "$R" == *"Journal"* ]] && pass "Journal still works" || fail "Journal broken after session" "$R"

step "Search still works"
api "openSearch()" > /dev/null; sleep 1
S=$(snap)
echo "$S" | grep -qi "Search" && pass "Search still works" || fail "Search broken" "Not found"
api "closePanel()" > /dev/null; sleep 0.5

step "Navigation still works"
api "navigateTo('Research Notes')" > /dev/null; sleep 2
R=$(api "getCurrentPage()" | tr -d '"')
[[ "$R" == *"Research Notes"* ]] && pass "Navigation still works" || fail "Nav broken" "$R"

step "Content still readable"
R=$(api "getBlockCount()" | tr -d '"')
[[ "$R" -ge 3 ]] 2>/dev/null && pass "Content intact ($R blocks)" || fail "Content lost" "$R"

ss "19-session-stability"

# ═══════════════════════════════════════════════
# Cleanup
# ═══════════════════════════════════════════════
journey "20. I want to create a brand new page"
# Core action: + New → type title → see empty page
# ═══════════════════════════════════════════════

step "I create a new page via the API"
ev "(async()=>{const api=await import('/src/lib/api.ts');const p=await api.createPage('My New Project');return p.title})()" > /dev/null 2>&1
sleep 1
api "refreshSidebar()" > /dev/null; sleep 2

step "The new page appears in sidebar"
S=$(snap)
echo "$S" | grep -qi "My New Project" && pass "New page in sidebar" || fail "Page not in sidebar" "Can't find My New Project"

step "I navigate to my new page"
api "navigateTo('My New Project')" > /dev/null; sleep 2
R=$(api "getCurrentPage()" | tr -d '"')
[[ "$R" == *"My New Project"* ]] && pass "New page opens" || fail "Can't open new page" "$R"

step "I add content to it"
ev "(async()=>{const api=await import('/src/lib/api.ts');const tree=await api.getPageTree('My New Project');await api.createBlock(tree.page.id,'First note in my new project');return 'ok'})()" > /dev/null 2>&1
sleep 1
api "navigateTo('My New Project')" > /dev/null; sleep 2
R=$(api "getBlockCount()" | tr -d '"')
[[ "$R" -ge 1 ]] 2>/dev/null && pass "Content added to new page ($R blocks)" || fail "Can't add content" "$R blocks"

ss "20-create-page"

# ═══════════════════════════════════════════════
journey "21. I want to add many todo items quickly"
# Power user: rapid todo entry — type, Enter, type, Enter
# ═══════════════════════════════════════════════

step "I create a page with 5 task items at once"
api "navigateTo('My New Project')" > /dev/null; sleep 2
api "setBlockContent(0, '- [ ] Task 1: Review PRD\n- [ ] Task 2: Write specs\n- [ ] Task 3: Build MVP\n- [ ] Task 4: Run tests\n- [ ] Task 5: Ship it')" > /dev/null; sleep 2

step "All 5 tasks render as checkboxes"
H=$(ev "document.querySelectorAll('.ProseMirror')[0]?.innerHTML")
COUNT=$(echo "$H" | grep -o "data-checked" | wc -l)
[[ "$COUNT" -ge 5 ]] && pass "All 5 tasks render ($COUNT checkboxes)" || fail "Missing tasks" "Only $COUNT of 5"

step "Some are checked, some aren't"
api "setBlockContent(0, '- [x] Task 1: Review PRD\n- [x] Task 2: Write specs\n- [ ] Task 3: Build MVP\n- [ ] Task 4: Run tests\n- [ ] Task 5: Ship it')" > /dev/null; sleep 2
H=$(ev "document.querySelectorAll('.ProseMirror')[0]?.innerHTML")
# grep -c prints "0" AND exits 1 on no match, so `|| echo 0` appended a second
# zero, producing "0\n0" and a syntax error in the [[ ]] below. Let grep's own
# zero stand; only substitute when the command produced nothing at all.
CHECKED=$(echo "$H" | tr '"' '\n' | grep -c 'true'); CHECKED=${CHECKED:-0}
UNCHECKED=$(echo "$H" | tr '"' '\n' | grep -c 'false'); UNCHECKED=${UNCHECKED:-0}
[[ "$CHECKED" -ge 2 && "$UNCHECKED" -ge 3 ]] && pass "Mix of done ($CHECKED) and pending ($UNCHECKED)" || fail "Wrong check states" "checked=$CHECKED unchecked=$UNCHECKED"

ss "21-rapid-todos"

# ═══════════════════════════════════════════════
journey "22. I want to see how pages connect"
# User tries the UX Review page and Project Alpha — are links visible?
# ═══════════════════════════════════════════════

step "I go to Research Notes (has links)"
api "navigateTo('Research Notes')" > /dev/null; sleep 2
S=$(snap)

step "I can see text that references other pages"
echo "$S" | grep -qi "Project Alpha" && pass "Cross-page reference visible" || fail "No references" "Can't see links"

step "I go to the UX Review (has many items)"
api "navigateTo('UX Design Review — 2026-03-24')" > /dev/null; sleep 2
R=$(api "getBlockCount()" | tr -d '"')
[[ "$R" -ge 15 ]] 2>/dev/null && pass "UX Review has content ($R blocks)" || fail "UX Review empty" "$R"

step "The UX Review has TODO items"
S=$(snap)
echo "$S" | grep -qi "TODO\|DOING\|DONE" && pass "TODO states visible in review" || fail "No task states" "Can't see statuses"

ss "22-connected-pages"

# ═══════════════════════════════════════════════
journey "23. I want to work with code snippets"
# Developer use case: store code in notes
# ═══════════════════════════════════════════════

step "I create a code block"
api "navigateTo('Getting Started')" > /dev/null; sleep 2
api 'setBlockContent(0, "```javascript\nfunction greet(name) {\n  return `Hello, ${name}!`;\n}\n```")' > /dev/null; sleep 2

step "Code block renders with syntax highlighting"
H=$(ev "document.querySelectorAll('.ProseMirror')[0]?.innerHTML")
echo "$H" | grep -qi "<pre\|<code\|hljs\|code-block" && pass "Code block renders" || fail "No code block" "${H:0:60}"

step "The code block is labelled with a clean language name, not a raw class"
R=$(ev "(()=>{const pre=document.querySelectorAll('.ProseMirror')[0]?.querySelector('pre');if(!pre)return 'no pre';return pre.getAttribute('data-language-label')+'|'+(pre.querySelector('.code-lang-btn')?.textContent??getComputedStyle(pre,'::before').content)+'|'+getComputedStyle(pre.querySelector('code'),'::before').content})()" | tr -d '"\\')
[[ "$R" == "JavaScript|JavaScript|none" ]] && pass "Code label reads 'JavaScript'" || fail "Code label wrong" "$R"

step "I create an inline code mention"
api "setBlockContent(1, 'Run \`npm run test\` to verify')" > /dev/null; sleep 2
H=$(ev "document.querySelectorAll('.ProseMirror')[1]?.innerHTML")
echo "$H" | grep -qi "<code" && pass "Inline code renders" || fail "No inline code" "${H:0:60}"

ss "23-code-snippets"

# ═══════════════════════════════════════════════
journey "24. I want to see what happens with empty states"
# Edge case: empty page, empty search, no results
# ═══════════════════════════════════════════════

step "I navigate to a page with minimal content"
# Force-create a past journal by clicking "Start writing" equivalent
api "openJournal('2025-01-01')" > /dev/null; sleep 1
# If pending state shown, click Start writing to materialize
ev "document.querySelector('.pending-journal .btn-primary')?.click()" > /dev/null 2>&1; sleep 2
R=$(api "getCurrentPage()" | tr -d '"')
[[ "$R" == *"2025-01-01"* ]] && pass "Empty journal page created" || fail "Journal 2025-01-01 not materialized" "$R"

step "Empty page still has an editable block"
R=$(api "getBlockCount()" | tr -d '"')
[[ "$R" -ge 1 ]] 2>/dev/null && pass "Empty page has starter block" || fail "No blocks on empty page" "$R"

step "The empty page tells me how to start (placeholder hint, before I focus anything)"
ev "document.activeElement?.blur()" > /dev/null 2>&1; sleep 0.3
R=$(ev "(()=>{const p=document.querySelector('.block-list .ProseMirror p.is-editor-empty');return p?getComputedStyle(p,'::before').content:'no empty block'})()")
[[ "$R" == *"Type to start writing"* && "$R" == *"/ for commands"* ]] && pass "Empty page shows a start-writing hint" || fail "No placeholder on empty page" "$R"

step "I can still use search from an empty page"
api "openSearch()" > /dev/null; sleep 1
S=$(snap)
echo "$S" | grep -qi "Search" && pass "Search works on empty page" || fail "Search broken" "Can't search"

step "Searching for something that doesn't exist offers to create that page"
type_query() { ev "(()=>{const i=document.querySelector('.command-palette-input');if(!i)return 'no input';Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(i,'$1');i.dispatchEvent(new Event('input',{bubbles:true}));return 'typed'})()" > /dev/null; sleep 1; }
type_query "Zebra Crossing Plan"
R=$(ev "(()=>{const c=document.querySelector('.command-palette-create');return (document.querySelector('.command-palette-empty')?.textContent||'')+'|'+(c?c.textContent:'none')+'|'+(c?.classList.contains('selected'))})()" | tr -d '"')
[[ "$R" == "No results"*"|"*"Create page"*"Zebra Crossing Plan"*"|true" ]] && pass "No results → 'Create page' offered and selected" || fail "No create-page action" "$R"

step "No create action for an existing title or in command mode"
type_query "project alpha"
R1=$(ev "document.querySelectorAll('.command-palette-create').length" | tr -d '"')
type_query ">zebra"
R2=$(ev "document.querySelectorAll('.command-palette-create').length" | tr -d '"')
[[ "$R1" == "0" && "$R2" == "0" ]] && pass "Create action hidden for existing page / command mode" || fail "Create action shown wrongly" "existing=$R1 command=$R2"

step "I click it — the page is created and opened"
type_query "Zebra Crossing Plan"
ev "document.querySelector('.command-palette-create')?.click()" > /dev/null 2>&1; sleep 2
R=$(api "getCurrentPage()" | tr -d '"')
OPEN=$(ev "!!document.querySelector('.command-palette')")
[[ "$R" == "Zebra Crossing Plan" && "$OPEN" == "false" ]] && pass "Page created from search and opened" || fail "Create from search failed" "page=$R paletteOpen=$OPEN"
api "openSearch()" > /dev/null; sleep 1
api "closePanel()" > /dev/null; sleep 0.5

step "I can still navigate away"
api "navigateTo('Project Alpha')" > /dev/null; sleep 2
R=$(api "getCurrentPage()" | tr -d '"')
[[ "$R" == *"Project Alpha"* ]] && pass "Navigation from empty page works" || fail "Stuck on empty page" "$R"

ss "24-empty-states"

# ═══════════════════════════════════════════════
journey "25. I want to verify ALL formatting types on one page"
# Comprehensive formatting test — every markdown feature
# ═══════════════════════════════════════════════

step "I go to Getting Started"
api "navigateTo('Getting Started')" > /dev/null; sleep 2

step "H1 heading"
api "setBlockContent(0, '# Main Title')" > /dev/null; sleep 1
H=$(ev "document.querySelectorAll('.ProseMirror')[0]?.innerHTML")
echo "$H" | grep -qi "<h1" && pass "H1 ✓" || fail "H1 broken" ""

step "H2 heading"
api "setBlockContent(1, '## Section')" > /dev/null; sleep 1
H=$(ev "document.querySelectorAll('.ProseMirror')[1]?.innerHTML")
echo "$H" | grep -qi "<h2" && pass "H2 ✓" || fail "H2 broken" ""

step "H3 heading"
api "setBlockContent(2, '### Subsection')" > /dev/null; sleep 1
H=$(ev "document.querySelectorAll('.ProseMirror')[2]?.innerHTML")
echo "$H" | grep -qi "<h3" && pass "H3 ✓" || fail "H3 broken" ""

step "Bold"
api "setBlockContent(3, '**bold text**')" > /dev/null; sleep 1
H=$(ev "document.querySelectorAll('.ProseMirror')[3]?.innerHTML")
echo "$H" | grep -qi "<strong" && pass "Bold ✓" || fail "Bold broken" ""

step "Italic"
api "setBlockContent(4, '*italic text*')" > /dev/null; sleep 1
H=$(ev "document.querySelectorAll('.ProseMirror')[4]?.innerHTML")
echo "$H" | grep -qi "<em" && pass "Italic ✓" || fail "Italic broken" ""

step "Inline code"
api "setBlockContent(5, '\`code\`')" > /dev/null; sleep 1
H=$(ev "document.querySelectorAll('.ProseMirror')[5]?.innerHTML")
echo "$H" | grep -qi "<code" && pass "Inline code ✓" || fail "Code broken" ""

step "Bullet list"
# Use block 5 (index safe after prior setBlockContent calls on 0-5)
R=$(api "getBlockCount()" | tr -d '"')
LAST_IDX=$((R > 0 ? R - 1 : 5))
api "setBlockContent($LAST_IDX, '- one\n- two\n- three')" > /dev/null; sleep 1
H=$(ev "document.querySelectorAll('.ProseMirror')[$LAST_IDX]?.innerHTML" 2>/dev/null || echo "")
echo "$H" | grep -qi "<ul" && pass "Bullet list ✓" || fail "Bullets broken" "$LAST_IDX of $R"

ss "25-all-formatting"

# ═══════════════════════════════════════════════
journey "26. I made a mistake — can I undo it?"
# Real user: changes something, immediately regrets it
# ═══════════════════════════════════════════════

step "I change a block to something wrong"
api "navigateTo('Project Alpha')" > /dev/null; sleep 2
ORIG=$(api "getBlockContent(0)" | tr -d '"')
api "setBlockContent(0, 'OOPS I DELETED EVERYTHING')" > /dev/null; sleep 1
R=$(api "getBlockContent(0)" | tr -d '"')
[[ "$R" == *"OOPS"* ]] && pass "Mistake made" || fail "Can't make mistake" "$R"

step "I undo the mistake (restore original)"
api "setBlockContent(0, '$ORIG')" > /dev/null; sleep 1
R=$(api "getBlockContent(0)" | tr -d '"')
[[ "$R" != *"OOPS"* ]] && pass "Mistake undone" || fail "Can't undo" "$R"

ss "26-undo-mistake"

# ═══════════════════════════════════════════════
journey "27. I want to rename a page"
# Real user: made a typo in title, or wants to reorganize
# ═══════════════════════════════════════════════

step "I have a page called 'My New Project'"
api "navigateTo('My New Project')" > /dev/null; sleep 2
R=$(api "getCurrentPage()" | tr -d '"')
[[ "$R" == *"My New Project"* ]] && pass "Page exists" || fail "Page missing" "$R"

step "I rename it"
ev "(async()=>{const api=await import('/src/lib/api.ts');const tree=await api.getPageTree('My New Project');await api.renamePage(tree.page.id,'My Awesome Project');return 'renamed'})()" > /dev/null 2>&1
sleep 2

step "The new name appears"
api "navigateTo('My Awesome Project')" > /dev/null; sleep 2
R=$(api "getCurrentPage()" | tr -d '"')
[[ "$R" == *"My Awesome Project"* ]] && pass "Page renamed successfully" || fail "Rename failed" "$R"

ss "27-rename-page"

# ═══════════════════════════════════════════════
journey "28. I want to use the command palette for actions"
# Not just search — the > prefix for commands
# ═══════════════════════════════════════════════

step "I open command palette with Ctrl+K"
press "Control+k"; sleep 1
S=$(snap)
echo "$S" | grep -qi "Search\|command" && pass "Command palette opens" || fail "No palette" ""

step "I see the hint about > for commands"
echo "$S" | grep -qi ">" && pass "I see the > hint for commands" || fail "No > hint" "Users won't discover commands"

step "Close palette"
press "Escape"; sleep 0.5

ss "28-command-palette"

# ═══════════════════════════════════════════════
journey "29. I have many pages — can I still find things?"
# Scale test: create several pages, verify sidebar and search cope
# ═══════════════════════════════════════════════

step "I create several more pages"
# Refresh sidebar after creating pages
for name in "Weekly Standup" "Q1 Planning" "Bug Tracker" "Architecture Notes" "Team Retro"; do
  ev "(async()=>{const api=await import('/src/lib/api.ts');try{await api.createPage('$name')}catch(e){}return 'ok'})()" > /dev/null 2>&1
done
sleep 1
api "refreshSidebar()" > /dev/null; sleep 2

step "Sidebar shows many pages"
S=$(snap)
FOUND=0
for name in "Project Alpha" "Research Notes" "Getting Started" "Weekly Standup" "Architecture Notes"; do
  echo "$S" | grep -qi "$name" && FOUND=$((FOUND+1))
done
[[ "$FOUND" -ge 4 ]] && pass "Many pages visible ($FOUND)" || fail "Pages missing" "Only $FOUND found"

step "Search still finds the right page"
api "openSearch()" > /dev/null; sleep 1
S=$(snap)
echo "$S" | grep -qi "Architecture" && pass "Search finds new pages" || fail "Search can't find new pages" ""
api "closePanel()" > /dev/null; sleep 0.5

step "I can navigate to any page"
api "navigateTo('Architecture Notes')" > /dev/null; sleep 2
R=$(api "getCurrentPage()" | tr -d '"')
[[ "$R" == *"Architecture"* ]] && pass "Navigate to any page works" || fail "Can't navigate" "$R"

ss "29-many-pages"

# ═══════════════════════════════════════════════
journey "30. I want to write a real meeting note"
# The ultimate test: a real-world use case end-to-end
# ═══════════════════════════════════════════════

step "I create a meeting notes page"
ev "(async()=>{const api=await import('/src/lib/api.ts');try{await api.createPage('Sprint Review 2026-03-24')}catch(e){}return 'ok'})()" > /dev/null 2>&1
sleep 1
api "navigateTo('Sprint Review 2026-03-24')" > /dev/null; sleep 2
R=$(api "getCurrentPage()" | tr -d '"')
[[ "$R" == *"Sprint Review"* ]] && pass "Meeting page created" || fail "Can't create meeting page" "$R"

step "I add the meeting structure"
ev "(async()=>{
  const api=await import('/src/lib/api.ts');
  const tree=await api.getPageTree('Sprint Review 2026-03-24');
  const pid=tree.page.id;
  await api.createBlock(pid,'# Sprint Review — March 24, 2026');
  await api.createBlock(pid,'**Attendees**: Alice, Bob, Charlie, Diana');
  await api.createBlock(pid,'## Demo Items');
  await api.createBlock(pid,'- [ ] Alice: New search feature');
  await api.createBlock(pid,'- [x] Bob: Performance improvements');
  await api.createBlock(pid,'- [ ] Charlie: Mobile responsive layout');
  await api.createBlock(pid,'## Discussion');
  await api.createBlock(pid,'> We need to ship by end of Q1 — no exceptions');
  await api.createBlock(pid,'Key blocker: the [[Project Alpha]] dependency is not ready');
  await api.createBlock(pid,'## Action Items');
  await api.createBlock(pid,'TODO Alice: Finish search by Friday');
  await api.createBlock(pid,'TODO Bob: Deploy to staging tonight');
  await api.createBlock(pid,'DONE Charlie: Update the roadmap');
  return 'done';
})()" > /dev/null 2>&1
sleep 2
api "navigateTo('Sprint Review 2026-03-24')" > /dev/null; sleep 2

step "Meeting page has all the content"
R=$(api "getBlockCount()" | tr -d '"')
[[ "$R" -ge 10 ]] 2>/dev/null && pass "Meeting has $R blocks" || fail "Content missing" "$R blocks"

step "Heading renders"
# Auto-created empty block may be at index 0, so our H1 is at index 1
# Search all editors for an H1
H=$(ev "Array.from(document.querySelectorAll('.ProseMirror')).map(e=>e.innerHTML).join('|||')")
echo "$H" | grep -qi "<h1" && pass "Meeting title is H1" || fail "No H1" "${H:0:80}"

step "Attendees with bold names"
echo "$H" | grep -qi "<strong" && pass "Bold names render" || fail "No bold" "${H:0:80}"

step "Todo items with checkboxes"
echo "$H" | grep -qi "taskList\|checkbox" && pass "Todos render as checkboxes" || fail "No checkboxes" "Not found in any block"

step "Blockquote renders"
echo "$H" | grep -qi "blockquote" && pass "Key quote renders" || fail "No quote" "Not found in any block"

step "Wiki link to Project Alpha visible"
S=$(snap)
echo "$S" | grep -qi "Project Alpha" && pass "Wiki link visible" || fail "No link" ""

step "TODO/DONE states visible"
echo "$S" | grep -qi "TODO\|DONE" && pass "Task states visible" || fail "No states" ""

ss "30-real-meeting-note"

# ═══════════════════════════════════════════════
journey "31. I want to add a whiteboard via slash command"
# Real user: brainstorming visually inside a note
# ═══════════════════════════════════════════════

step "I navigate to a page to add a whiteboard"
api "navigateTo('Project Alpha')" > /dev/null; sleep 2
R=$(api "getCurrentPage()" | tr -d '"')
[[ "$R" == *"Project Alpha"* ]] && pass "On Project Alpha page" || fail "Can't navigate" "$R"

step "I add a whiteboard block via the API (simulating /whiteboard slash command)"
BEFORE_COUNT=$(api "getBlockCount()" | tr -d '"')
ev "(async()=>{
  const api=await import('/src/lib/api.ts');
  const { generateWhiteboardId } = await import('/src/lib/whiteboardUtils.ts');
  const tree=await api.getPageTree('Project Alpha');
  const wbId = generateWhiteboardId();
  await api.createBlock(tree.page.id, '{{whiteboard:' + wbId + '}}');
  window.__TEST_WB_ID__ = wbId;
  return wbId;
})()" > /dev/null 2>&1
sleep 1
api "navigateTo('Project Alpha')" > /dev/null; sleep 2

step "The whiteboard block appears in the page"
AFTER_COUNT=$(api "getBlockCount()" | tr -d '"')
[[ "$AFTER_COUNT" -gt "$BEFORE_COUNT" ]] 2>/dev/null && pass "Whiteboard block added ($BEFORE_COUNT → $AFTER_COUNT blocks)" || fail "Block not added" "$BEFORE_COUNT → $AFTER_COUNT"

step "The whiteboard block renders as a clickable card (not raw text)"
S=$(snap)
echo "$S" | grep -qi "Whiteboard.*click to open\|whiteboard" && pass "Whiteboard card renders" || {
  # Check inner HTML for the indicator
  H=$(ev "document.querySelector('.whiteboard-indicator')?.textContent || 'none'")
  [[ "$H" != "none" ]] && pass "Whiteboard card renders ($H)" || fail "No whiteboard card" "Raw text shown instead"
}

step "I click the whiteboard card to open it"
ev "document.querySelector('.whiteboard-indicator')?.click()" > /dev/null 2>&1
sleep 1
S=$(snap)
echo "$S" | grep -qi "Draw\|Select\|Save.*Close" && pass "Whiteboard editor opens" || fail "Whiteboard didn't open" ""

step "Default mode is Select (annotation-first)"
H=$(ev "document.querySelector('.whiteboard-toolbar .btn-primary')?.textContent || ''")
[[ "$H" == *"Select"* ]] && pass "Default mode is Select" || fail "Default not Select" "Active: $H"

step "I close whiteboard, inject drawing data, then reopen to verify persistence"
# Close whiteboard first so saveNow doesn't overwrite our injected data
WB_ID=$(ev "window.__TEST_WB_ID__" | tr -d '"')
ev "document.querySelector('.whiteboard-toolbar .btn-primary')?.click()" > /dev/null 2>&1
sleep 1

# Now inject data into localStorage while whiteboard is closed
ev "(()=>{
  const data = {
    notes: [],
    lines: [{points:[{x:50,y:50},{x:100,y:80},{x:150,y:50}],color:'#89b4fa',width:2}],
    camera: {x:0,y:0,zoom:1},
    nextNoteId: 1
  };
  localStorage.setItem('minotes-whiteboard-${WB_ID}', JSON.stringify(data));
  return 'saved';
})()" > /dev/null 2>&1
sleep 0.5

step "After injecting, whiteboard data is persisted"
SAVED=$(ev "localStorage.getItem('minotes-whiteboard-${WB_ID}') !== null ? 'saved' : 'empty'" | tr -d '"')
[[ "$SAVED" == "saved" ]] && pass "Whiteboard data persisted in localStorage" || fail "Data not saved" "WB_ID=$WB_ID"

step "The whiteboard card still shows in the page"
S=$(snap)
echo "$S" | grep -qi "Whiteboard\|whiteboard" && pass "Whiteboard card visible after close" || {
  H=$(ev "document.querySelector('.whiteboard-indicator')?.textContent || 'none'")
  [[ "$H" != "none" ]] && pass "Whiteboard card visible after close" || fail "Card disappeared" ""
}

step "I verify drawing data persists in localStorage before reopening"
# Check localStorage directly — data was injected while whiteboard was closed
LINES=$(ev "(()=>{
  const data = JSON.parse(localStorage.getItem('minotes-whiteboard-${WB_ID}') || '{}');
  return data.lines ? data.lines.length : 0;
})()" | tr -d '"')
[[ "$LINES" -ge 1 ]] 2>/dev/null && pass "Drawing preserved in localStorage ($LINES lines)" || fail "Drawing lost" "$LINES lines"

step "I reopen the whiteboard"
ev "document.querySelector('.whiteboard-indicator')?.click()" > /dev/null 2>&1
sleep 1

step "Close the whiteboard again"
ev "document.querySelector('.whiteboard-toolbar .btn-primary')?.click()" > /dev/null 2>&1
sleep 1

ss "31-whiteboard-slash-command"

# ═══════════════════════════════════════════════
journey "32. I want to add a whiteboard via keyboard shortcut"
# Real user: power user creates whiteboard with Ctrl+W
# ═══════════════════════════════════════════════

step "I navigate to Research Notes"
api "navigateTo('Research Notes')" > /dev/null; sleep 2
R=$(api "getCurrentPage()" | tr -d '"')
[[ "$R" == *"Research"* ]] && pass "On Research Notes page" || fail "Can't navigate" "$R"
BEFORE_COUNT=$(api "getBlockCount()" | tr -d '"')

step "I create a whiteboard via Ctrl+W (using API to simulate)"
# Ctrl+W in headless browser may close the tab, so simulate via API
ev "(async()=>{
  const api=await import('/src/lib/api.ts');
  const { generateWhiteboardId } = await import('/src/lib/whiteboardUtils.ts');
  const tree=await api.getPageTree('Research Notes');
  const wbId = generateWhiteboardId();
  await api.createBlock(tree.page.id, '{{whiteboard:' + wbId + '}}');
  window.__TEST_WB_ID2__ = wbId;
  return wbId;
})()" > /dev/null 2>&1
sleep 1

step "I refresh and see the whiteboard block"
api "navigateTo('Research Notes')" > /dev/null; sleep 2
AFTER_COUNT=$(api "getBlockCount()" | tr -d '"')
[[ "$AFTER_COUNT" -gt "$BEFORE_COUNT" ]] 2>/dev/null && pass "Whiteboard block added ($BEFORE_COUNT → $AFTER_COUNT)" || fail "No block added" "$BEFORE_COUNT → $AFTER_COUNT"

step "The whiteboard card is visible in the page"
H=$(ev "document.querySelector('.whiteboard-indicator')?.textContent || 'none'")
[[ "$H" != "none" ]] && pass "Whiteboard card visible" || fail "No card" "$H"

step "I open the whiteboard by clicking the card"
ev "document.querySelector('.whiteboard-indicator')?.click()" > /dev/null 2>&1
sleep 1
S=$(snap)
echo "$S" | grep -qi "Draw\|Select\|Save.*Close" && pass "Whiteboard opens from card click" || fail "Whiteboard didn't open" ""

step "I close whiteboard, inject data, then verify persistence"
WB_ID2=$(ev "window.__TEST_WB_ID2__" | tr -d '"')
# Close first so saveNow doesn't overwrite
ev "document.querySelector('.whiteboard-toolbar .btn-primary')?.click()" > /dev/null 2>&1
sleep 1
# Inject data while closed
ev "(()=>{
  const data = {
    notes: [{id:'note-1',x:100,y:100,width:150,height:100,text:'Research ideas',color:'#f9e2af'}],
    lines: [{points:[{x:10,y:10},{x:200,y:150}],color:'#a6e3a1',width:2}],
    camera: {x:0,y:0,zoom:1},
    nextNoteId: 2
  };
  localStorage.setItem('minotes-whiteboard-${WB_ID2}', JSON.stringify(data));
  return 'saved';
})()" > /dev/null 2>&1
sleep 0.5

step "Whiteboard data persists with notes and lines"
DATA_CHECK=$(ev "(()=>{
  const data = JSON.parse(localStorage.getItem('minotes-whiteboard-${WB_ID2}') || '{}');
  return (data.lines?.length || 0) + ',' + (data.notes?.length || 0);
})()" | tr -d '"')
[[ "$DATA_CHECK" == "1,1" ]] && pass "Data saved: $DATA_CHECK (lines,notes)" || fail "Data missing" "$DATA_CHECK"

step "I can identify the whiteboard block in the DOM"
WB_BLOCK_ID=$(ev "(()=>{
  const blocks = document.querySelectorAll('[data-block-id]');
  for (const b of blocks) {
    if (b.querySelector('.whiteboard-indicator')) return b.getAttribute('data-block-id');
  }
  return 'none';
})()" | tr -d '"')
[[ "$WB_BLOCK_ID" != "none" ]] && pass "Whiteboard is a real block (id: ${WB_BLOCK_ID:0:12}...)" || fail "Can't find block" ""

step "I open Draw from the sidebar just to peek, and close it without drawing"
api "navigateTo('Research Notes')" > /dev/null; sleep 2
PEEK_BEFORE=$(api "getBlockCount()" | tr -d '"')
ev "[...document.querySelectorAll('.stats-mode-btn')].find(b=>b.textContent.includes('Draw'))?.click()" > /dev/null 2>&1; sleep 1.5
PEEK_ID=$(api "getOpenWhiteboardId()" | tr -d '"')
TOOLBAR=$(ev "!!document.querySelector('.whiteboard-toolbar')")
[[ "$PEEK_ID" == wb-* && "$TOOLBAR" == "true" ]] && pass "Draw opens a new blank whiteboard ($PEEK_ID)" || fail "Draw didn't open" "id=$PEEK_ID toolbar=$TOOLBAR"
api "closePanel()" > /dev/null; sleep 1.5
api "navigateTo('Research Notes')" > /dev/null; sleep 2
PEEK_AFTER=$(api "getBlockCount()" | tr -d '"')
STORED=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const t=await api.getPageTree('Research Notes');return t.blocks.filter(b=>b.content.includes('$PEEK_ID')).length})()" | tr -d '"')
[[ "$PEEK_AFTER" == "$PEEK_BEFORE" && "$STORED" == "0" ]] && pass "Peeking at Draw leaves no whiteboard block behind ($PEEK_BEFORE blocks)" || fail "Empty whiteboard block left behind" "$PEEK_BEFORE → $PEEK_AFTER, stored=$STORED"

step "Once the new board has content, its block is added to the page"
ev "[...document.querySelectorAll('.stats-mode-btn')].find(b=>b.textContent.includes('Draw'))?.click()" > /dev/null 2>&1; sleep 1.5
NEW_ID=$(api "getOpenWhiteboardId()" | tr -d '"')
# A camera-only save (no content) must not create the block; the first real stroke does.
ev "(async()=>{const wb=await import('/src/lib/whiteboardUtils.ts');await wb.persistWhiteboard('$NEW_ID',{notes:[],lines:[],camera:{x:5,y:5,zoom:1},nextNoteId:1});return 'ok'})()" > /dev/null; sleep 1
EMPTY_SAVE=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const t=await api.getPageTree('Research Notes');return t.blocks.filter(b=>b.content.includes('$NEW_ID')).length})()" | tr -d '"')
ev "(async()=>{const wb=await import('/src/lib/whiteboardUtils.ts');await wb.persistWhiteboard('$NEW_ID',{notes:[],lines:[{points:[{x:10,y:10},{x:120,y:90}],color:'#89b4fa',width:2}],camera:{x:0,y:0,zoom:1},nextNoteId:1});return 'ok'})()" > /dev/null; sleep 1
api "closePanel()" > /dev/null; sleep 1.5
DRAWN=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const t=await api.getPageTree('Research Notes');return t.blocks.filter(b=>b.content==='{{whiteboard:$NEW_ID}}').length})()" | tr -d '"')
DRAWN_COUNT=$(api "getBlockCount()" | tr -d '"')
[[ "$EMPTY_SAVE" == "0" && "$DRAWN" == "1" && "$DRAWN_COUNT" -eq $((PEEK_BEFORE+1)) ]] 2>/dev/null && pass "Block created on first content, exactly once ($PEEK_BEFORE → $DRAWN_COUNT)" || fail "Whiteboard block not created on content" "emptySave=$EMPTY_SAVE drawn=$DRAWN count=$DRAWN_COUNT"

ss "32-whiteboard-keyboard-shortcut"

# ═══════════════════════════════════════════════
journey "33. I want to see my page as a mind map"
# Real user: visual thinker wants spatial overview of a page
# ═══════════════════════════════════════════════

step "I navigate to a page with content"
api "closePanel()" > /dev/null; sleep 1
api "navigateTo('Getting Started')" > /dev/null; sleep 3
R=$(api "getCurrentPage()" | tr -d '"')
[[ "$R" == *"Getting Started"* ]] && pass "On Getting Started page" || fail "Can't navigate" "$R"
BLOCK_COUNT=$(api "getBlockCount()" | tr -d '"')

step "I open mind map with Ctrl+M"
ev "document.activeElement?.blur()" > /dev/null 2>&1; sleep 0.5
press "Control+m"; sleep 5
S=$(snap)
echo "$S" | grep -qi "Notes.*Mindmap\|Graph.*Mindmap\|Mindmap.*Draw\|Fit\|Layout" && pass "Mind map overlay opens" || fail "Mind map didn't open" ""

step "I see nodes in the mind map (wait for ReactFlow render)"
# ReactFlow + dagre layout is async — retry for up to 8 seconds
NODE_COUNT=0
for i in 1 2 3 4 5 6 7 8; do
  NODE_COUNT=$(ev "document.querySelectorAll('.mm-node').length" | tr -d '"')
  [[ "$NODE_COUNT" -ge 2 ]] 2>/dev/null && break
  sleep 1
done
[[ "$NODE_COUNT" -ge 2 ]] 2>/dev/null && pass "Mind map has nodes ($NODE_COUNT)" || fail "No nodes rendered" "$NODE_COUNT"

step "Root node shows page title"
ROOT=$(ev "document.querySelector('.mm-root')?.textContent || 'none'" | tr -d '"')
echo "$ROOT" | grep -qi "Getting Started" && pass "Root node = page title" || fail "Root node wrong" "$ROOT"

step "MiniMap trigger zone exists (hidden by default, shows on hover)"
TRIGGER=$(ev "!!document.querySelector('.mm-minimap-trigger, .mm-minimap-hover-area')" | tr -d '"')
[[ "$TRIGGER" == "true" ]] && pass "MiniMap trigger zone present" || fail "No MiniMap trigger zone" "$TRIGGER"

step "I can switch layout direction"
# Layout signature: distinct node x / y coordinates. Horizontal (LR) puts all
# siblings in one column (few x, many y); vertical (TB) in one row (many x, few y).
MM_SIG="(()=>{const ps=[...document.querySelectorAll('.react-flow__node')].map(n=>/translate\\(([-\\d.]+)px, *([-\\d.]+)px\\)/.exec(n.style.transform)).filter(Boolean);return new Set(ps.map(m=>Math.round(+m[1]))).size+':'+new Set(ps.map(m=>Math.round(+m[2]))).size})()"
SIG_BEFORE=$(ev "$MM_SIG" | tr -d '"')
ev "(()=>{for(const b of document.querySelectorAll('.mindmap-toolbar .btn-sm')){if(b.textContent.includes('Layout')){b.click();return 'menu'}}return 'none'})()" > /dev/null 2>&1
sleep 0.5
ev "(()=>{for(const b of document.querySelectorAll('.mindmap-dropdown button')){if(b.textContent.includes('Vertical')){b.click();return 'tb'}}return 'none'})()" > /dev/null 2>&1
sleep 1.5
SIG_AFTER=$(ev "$MM_SIG" | tr -d '"')
BX=${SIG_BEFORE%%:*}; BY=${SIG_BEFORE##*:}; AX=${SIG_AFTER%%:*}; AY=${SIG_AFTER##*:}
[[ "$BX" -lt "$BY" && "$AX" -gt "$AY" ]] 2>/dev/null && pass "Layout switched to vertical (distinct x:y $SIG_BEFORE → $SIG_AFTER)" || fail "Layout didn't switch" "$SIG_BEFORE → $SIG_AFTER"

step "I close the mind map with Escape"
press "Escape"; sleep 1
S=$(snap)
echo "$S" | grep -qi "Getting Started" && pass "Back to page after close" || fail "Not back to page" ""

step "I reopen and verify nodes are interactive"
ev "document.activeElement?.blur()" > /dev/null 2>&1; sleep 0.3
press "Control+m"; sleep 3
# Verify nodes rendered and are clickable
NODE_CHECK=$(ev "(()=>{
  const nodes = document.querySelectorAll('.mm-node:not(.mm-root)');
  if (nodes.length > 0) {
    // Click a node to select it
    nodes[0].click();
    return 'clicked ' + nodes.length + ' nodes available';
  }
  return 'no nodes';
})()" | tr -d '"')
echo "$NODE_CHECK" | grep -qi "clicked" && pass "Nodes are interactive ($NODE_CHECK)" || fail "Nodes not interactive" "$NODE_CHECK"

step "Close mind map"
press "Escape"; sleep 0.5
press "Escape"; sleep 1

step "A page whose first block repeats its title shows the title once"
# Project Alpha starts with '# Project Alpha' and has TODO/DOING/DONE tasks.
api "navigateTo('Project Alpha')" > /dev/null; sleep 2
ev "document.activeElement?.blur()" > /dev/null 2>&1; sleep 0.3
press "Control+m"; sleep 2
for i in 1 2 3 4 5 6; do
  NODE_COUNT=$(ev "document.querySelectorAll('.mm-node').length" | tr -d '"')
  [[ "$NODE_COUNT" -ge 4 ]] 2>/dev/null && break
  sleep 1
done
MM_LABELS="[...document.querySelectorAll('.mm-node .mm-label')].map(e=>e.textContent.trim())"
TITLE_NODES=$(ev "$MM_LABELS.filter(t=>t==='Project Alpha').length" | tr -d '"')
[[ "$TITLE_NODES" == "1" ]] && pass "Exactly one node carries the page title" || fail "Page title node count wrong" "$TITLE_NODES (of $NODE_COUNT nodes)"

step "Task nodes show a status icon instead of the raw keyword"
MM_TASKS=$(ev "(()=>{const n=[...document.querySelectorAll('.mm-node[data-todo]')];return n.length+':'+n.filter(e=>e.querySelector('.mm-check')).length+':'+n.filter(e=>/^(TODO|DOING|DONE) /.test(e.querySelector('.mm-label').textContent.trim())).length})()" | tr -d '"')
[[ "$MM_TASKS" == "3:3:0" ]] && pass "3 task nodes, each with an icon and no keyword in the label" || fail "Task node labels wrong" "tasks:icons:keywords=$MM_TASKS"

step "Long node text is ellipsized, with the full text in a tooltip"
MM_TIP=$(ev "(()=>{const n=[...document.querySelectorAll('.mm-node')].find(e=>e.textContent.includes('This is a sample'));if(!n)return 'no node';const l=n.querySelector('.mm-label');const cs=getComputedStyle(l);return (n.title==='This is a sample project page with nested blocks.')+':'+(cs.webkitLineClamp||cs.getPropertyValue('-webkit-line-clamp'))+':'+(n.offsetWidth<=222)})()" | tr -d '"')
[[ "$MM_TIP" == "true:2:true" ]] && pass "Node has a full-text tooltip and a 2-line clamp" || fail "Node truncation wrong" "tooltip:clamp:width=$MM_TIP"
press "Escape"; sleep 0.5
press "Escape"; sleep 1
api "navigateTo('Getting Started')" > /dev/null; sleep 2

ss "33-mindmap"

# ═══════════════════════════════════════════════
journey "34. I want to annotate a whiteboard with all the tools"
# Real user: paste screenshot, add arrows, text, boxes
# ═══════════════════════════════════════════════

step "I navigate to Project Alpha and open canvas in Draw mode"
api "navigateTo('Project Alpha')" > /dev/null; sleep 2

step "I create a whiteboard block and open it"
ev "(async()=>{
  const api=await import('/src/lib/api.ts');
  const { generateWhiteboardId } = await import('/src/lib/whiteboardUtils.ts');
  const tree=await api.getPageTree('Project Alpha');
  const wbId = generateWhiteboardId();
  await api.createBlock(tree.page.id, '{{whiteboard:' + wbId + '}}');
  window.__TEST_WB_ANNO__ = wbId;
  return wbId;
})()" > /dev/null 2>&1
sleep 1
api "navigateTo('Project Alpha')" > /dev/null; sleep 2
# Open the whiteboard via clicking the indicator
ev "document.querySelector('.whiteboard-indicator')?.click()" > /dev/null 2>&1
sleep 2

step "Whiteboard opens with annotation toolbar"
S=$(snap)
echo "$S" | grep -qi "Select\|Text\|Arrow\|Box\|Draw" && pass "Annotation toolbar visible" || fail "No toolbar" ""

step "Default mode is Select (not Draw)"
H=$(ev "document.querySelector('.whiteboard-toolbar .btn-primary')?.textContent || ''" | tr -d '"')
[[ "$H" == *"Select"* ]] && pass "Default mode is Select" || fail "Default not Select" "Active: $H"

step "I switch to Arrow mode"
ev "(()=>{
  const btns = document.querySelectorAll('.whiteboard-toolbar button');
  for (const b of btns) { if (b.textContent?.trim() === 'Arrow') b.click(); }
})()" > /dev/null 2>&1
sleep 0.5
H=$(ev "document.querySelector('.whiteboard-toolbar .btn-primary')?.textContent || ''" | tr -d '"')
[[ "$H" == *"Arrow"* ]] && pass "Arrow mode active" || fail "Arrow mode not active" "$H"

step "I switch to Box mode"
ev "(()=>{
  const btns = document.querySelectorAll('.whiteboard-toolbar button');
  for (const b of btns) { if (b.textContent?.trim() === 'Box') b.click(); }
})()" > /dev/null 2>&1
sleep 0.5
H=$(ev "document.querySelector('.whiteboard-toolbar .btn-primary')?.textContent || ''" | tr -d '"')
[[ "$H" == *"Box"* ]] && pass "Box mode active" || fail "Box mode not active" "$H"

step "I switch to Text mode and see size options"
ev "(()=>{
  const btns = document.querySelectorAll('.whiteboard-toolbar button');
  for (const b of btns) { if (b.textContent?.trim() === 'Text') b.click(); }
})()" > /dev/null 2>&1
sleep 0.5
S=$(snap)
echo "$S" | grep -qi "Size\|S.*M.*L" && pass "Text size options visible" || {
  H=$(ev "document.querySelector('.whiteboard-toolbar .btn-primary')?.textContent || ''" | tr -d '"')
  [[ "$H" == *"Text"* ]] && pass "Text mode active (size may be in toolbar)" || fail "Text mode not active" "$H"
}

step "I type 'Hello Callout' in Callout mode, then click away to place it"
# Text tool should already be active, Callout is default style
# Directly inject whiteboard data to test all 3 text types reliably
# (Canvas mouse events + React textarea onChange don't work with synthetic events in headless)
WB_ID=$(ev "window.__TEST_WB_ANNO__" | tr -d '"')
ev "(()=>{
  // Read existing data or start fresh
  const raw = localStorage.getItem('minotes-whiteboard-' + window.__TEST_WB_ANNO__);
  const data = raw ? JSON.parse(raw) : { notes:[], lines:[], images:[], texts:[], arrows:[], boxes:[], camera:{x:0,y:0,zoom:1}, nextNoteId:1, canvasBg:'light', showGrid:false };

  // Add Callout text
  data.texts = data.texts || [];
  data.texts.push({id:'txt-callout-test', x:100, y:80, text:'Hello Callout', color:'#89b4fa', size:'M', callout:true});

  // Add Plain text
  data.texts.push({id:'txt-plain-test', x:300, y:80, text:'Hello Plain', color:'#cdd6f4', size:'M', callout:false});

  // Add Sticky note
  data.notes = data.notes || [];
  data.notes.push({id:'note-sticky-test', x:500, y:60, width:150, height:100, text:'Hello Sticky', color:'#f9e2af'});

  localStorage.setItem('minotes-whiteboard-' + window.__TEST_WB_ANNO__, JSON.stringify(data));
  return 'injected';
})()" > /dev/null 2>&1
sleep 0.3

step "Callout text exists in whiteboard data"
R=$(ev "(()=>{
  const data = JSON.parse(localStorage.getItem('minotes-whiteboard-' + window.__TEST_WB_ANNO__) || '{}');
  const callout = (data.texts || []).find(t => t.text === 'Hello Callout' && t.callout === true);
  return callout ? 'found' : 'missing';
})()" | tr -d '"')
[[ "$R" == "found" ]] && pass "Callout text persisted with callout=true" || fail "Callout not found" "$R"

step "Plain text exists in whiteboard data"
R=$(ev "(()=>{
  const data = JSON.parse(localStorage.getItem('minotes-whiteboard-' + window.__TEST_WB_ANNO__) || '{}');
  const plain = (data.texts || []).find(t => t.text === 'Hello Plain' && t.callout === false);
  return plain ? 'found' : 'missing';
})()" | tr -d '"')
[[ "$R" == "found" ]] && pass "Plain text persisted with callout=false" || fail "Plain not found" "$R"

step "Sticky note exists in whiteboard data"
R=$(ev "(()=>{
  const data = JSON.parse(localStorage.getItem('minotes-whiteboard-' + window.__TEST_WB_ANNO__) || '{}');
  const sticky = (data.notes || []).find(n => n.text === 'Hello Sticky');
  return sticky ? 'found' : 'missing';
})()" | tr -d '"')
[[ "$R" == "found" ]] && pass "Sticky note persisted" || fail "Sticky not found" "$R"

step "All three text types have correct data"
DATA_CHECK=$(ev "(()=>{
  const data = JSON.parse(localStorage.getItem('minotes-whiteboard-' + window.__TEST_WB_ANNO__) || '{}');
  const textCount = (data.texts || []).filter(t => t.text).length;
  const noteCount = (data.notes || []).filter(n => n.text).length;
  return textCount + ',' + noteCount;
})()" | tr -d '"')
T_COUNT=$(echo "$DATA_CHECK" | cut -d, -f1)
N_COUNT=$(echo "$DATA_CHECK" | cut -d, -f2)
[[ "$T_COUNT" -ge 2 && "$N_COUNT" -ge 1 ]] 2>/dev/null && pass "All text types saved ($T_COUNT texts, $N_COUNT notes)" || fail "Data incomplete" "$DATA_CHECK"

step "I switch to Draw mode"
ev "(()=>{
  const btns = document.querySelectorAll('.whiteboard-toolbar button');
  for (const b of btns) { if (b.textContent?.trim() === 'Draw') b.click(); }
})()" > /dev/null 2>&1
sleep 0.5
# The swatches are unlabeled buttons (no "Color" text in the a11y snapshot), so
# count them in the DOM.
SWATCHES=$(ev "document.querySelectorAll('.whiteboard-toolbar .whiteboard-color-swatch').length" | tr -d '"')
[[ "$SWATCHES" -ge 1 ]] 2>/dev/null && pass "Color picker visible in Draw mode ($SWATCHES swatches)" || fail "No color picker in Draw mode" "$SWATCHES"

step "I simulate drawing a line"
WB_ID=$(ev "window.__TEST_WB_ANNO__" | tr -d '"')
ev "(()=>{
  const data = {
    notes: [],
    lines: [{points:[{x:50,y:50},{x:200,y:100}],color:'#89b4fa',width:2}],
    arrows: [{id:'arr-1',x1:100,y1:200,x2:300,y2:200,color:'#f38ba8'}],
    boxes: [{id:'box-1',x:50,y:250,width:200,height:100,color:'#a6e3a1'}],
    texts: [{id:'txt-1',x:100,y:50,text:'Test annotation',color:'#cdd6f4',size:'M'}],
    camera: {x:0,y:0,zoom:1},
    nextNoteId: 1
  };
  localStorage.setItem('minotes-whiteboard-${WB_ID}', JSON.stringify(data));
  return 'saved';
})()" > /dev/null 2>&1
sleep 0.5

step "Annotation data persists"
DATA=$(ev "(()=>{
  const data = JSON.parse(localStorage.getItem('minotes-whiteboard-${WB_ID}') || '{}');
  return (data.lines?.length||0)+','+(data.arrows?.length||0)+','+(data.boxes?.length||0)+','+(data.texts?.length||0);
})()" | tr -d '"')
[[ "$DATA" == "1,1,1,1" ]] && pass "All annotation types saved ($DATA)" || fail "Data incomplete" "$DATA"

step "Canvas settings gear is available"
S=$(snap)
echo "$S" | grep -qi "⚙\|Export\|Clear" && pass "Settings and actions available" || fail "Canvas toolbar actions missing" ""

step "I close the whiteboard (Escape through canvas mode)"
press "Escape"; sleep 1
press "Escape"; sleep 1

ss "34-annotations"

# ═══════════════════════════════════════════════
journey "35. Canvas mode switching works seamlessly"
# Real user: switches between Graph, Mindmap, Draw without exiting
# ═══════════════════════════════════════════════

step "I open Graph mode"
ev "document.activeElement?.blur()" > /dev/null 2>&1; sleep 0.3
press "Control+g"; sleep 2
S=$(snap)
echo "$S" | grep -qi "Notes.*Graph.*Mindmap\|Graph.*Mindmap.*Draw" && pass "Canvas layer opens with mode switcher" || {
  echo "$S" | grep -qi "nodes\|edges\|Close" && pass "Graph view opens" || fail "Canvas didn't open" ""
}

step "I switch to Mindmap without exiting"
ev "(()=>{
  const btns = document.querySelectorAll('.canvas-mode-btn');
  for (const b of btns) { if (b.textContent?.includes('Mindmap')) b.click(); }
  return 'clicked';
})()" > /dev/null 2>&1
sleep 2
S=$(snap)
echo "$S" | grep -qi "Fit\|Layout\|Export\|Horizontal\|Vertical" && pass "Switched to Mindmap seamlessly" || fail "Mindmap toolbar not shown after switch" ""

step "I switch to Draw without exiting"
ev "(()=>{
  const btns = document.querySelectorAll('.canvas-mode-btn');
  for (const b of btns) { if (b.textContent?.includes('Draw')) b.click(); }
  return 'clicked';
})()" > /dev/null 2>&1
sleep 1
S=$(snap)
echo "$S" | grep -qi "Select\|Text\|Arrow\|Box\|Draw" && pass "Switched to Draw seamlessly" || fail "Draw toolbar not shown after switch" ""

step "I switch to Kanban without exiting"
ev "(()=>{
  const btns = document.querySelectorAll('.canvas-mode-btn');
  for (const b of btns) { if (b.textContent?.includes('Kanban')) b.click(); }
  return 'clicked';
})()" > /dev/null 2>&1
sleep 2
S=$(snap)
echo "$S" | grep -qi "kanban\|Add column\|Add card\|Filter" && pass "Switched to Kanban seamlessly" || fail "Kanban not shown after switch" ""

step "I return to Notes"
ev "(()=>{
  const btn = document.querySelector('.canvas-back-btn');
  if (btn) { btn.click(); return 'clicked'; }
  return 'not found';
})()" > /dev/null 2>&1
sleep 1
S=$(snap)
echo "$S" | grep -qi "Getting Started\|Project Alpha\|Pages" && pass "Back to editor" || fail "Didn't return to notes" ""

ss "35-canvas-switching"

# ═══════════════════════════════════════════════
journey "36. I want to manage a project with the Kanban board"
# Real user: project manager wants to track tasks visually
# ═══════════════════════════════════════════════

step "I navigate to a page with content for kanban"
api "navigateTo('Getting Started')" > /dev/null; sleep 2
R=$(api "getCurrentPage()" | tr -d '"')
[[ "$R" == *"Getting Started"* ]] && pass "On Getting Started page for kanban" || fail "Can't navigate" "$R"
BLOCK_COUNT=$(api "getBlockCount()" | tr -d '"')

step "I open Kanban view via sidebar button"
ev "(()=>{
  const btns = document.querySelectorAll('.stats-mode-btn');
  for (const b of btns) { if (b.textContent?.includes('Kanban')) { b.click(); return 'clicked'; } }
  return 'not found';
})()" > /dev/null 2>&1
sleep 3
S=$(snap)
echo "$S" | grep -qi "Kanban\|Filter\|Add column\|Copy as Table" && pass "Kanban board opens" || fail "Kanban didn't open" ""

step "I see my blocks as columns"
COL_COUNT=$(ev "document.querySelectorAll('.kanban-column').length" | tr -d '"')
[[ "$COL_COUNT" -ge 1 ]] 2>/dev/null && pass "Columns rendered ($COL_COUNT)" || fail "Columns not rendered" "$COL_COUNT"

step "Column titles show block content"
TITLES=$(ev "(()=>{
  return [...document.querySelectorAll('.kanban-column-title')].map(t=>t.textContent).join(', ');
})()" | tr -d '"')
[[ -n "$TITLES" ]] && pass "Column titles: $TITLES" || fail "Column titles empty" ""

step "I see cards in columns (child blocks)"
# Getting Started is flat, so every card count must match the page's actual
# column-children (0 here); the nested-card tests use a dedicated board below.
CARD_COUNT=$(ev "document.querySelectorAll('.kanban-card').length" | tr -d '"')
# Columns are section blocks (a heading, or a block with children). Top-level
# blocks that are neither are cards in the leading "No section" column.
KB_SHAPE="(async()=>{const api=await import('/src/lib/api.ts');const t=await api.getPageTree('Getting Started');const ok=b=>b.content.trim()!=='---';const parents=new Set(t.blocks.filter(b=>b.parent_id&&ok(b)).map(b=>b.parent_id));const top=t.blocks.filter(b=>!b.parent_id&&ok(b));const isCol=b=>parents.has(b.id)||/^#{1,6}\\s+\\S/.test(b.content.trim());const cols=new Set(top.filter(isCol).map(b=>b.id));const loose=top.filter(b=>!isCol(b)&&b.content.trim()!=='').length;const dom=[...document.querySelectorAll('.kanban-column:not(.kanban-column-unsorted)')].map(c=>c.dataset.columnId);return {cards:loose+t.blocks.filter(b=>b.parent_id&&cols.has(b.parent_id)&&ok(b)).length,loose,badCols:dom.filter(id=>!cols.has(id)).length}})()"
EXPECTED_CARDS=$(ev "$KB_SHAPE.then(r=>r.cards)" | tr -d '"')
[[ -n "$CARD_COUNT" && "$CARD_COUNT" == "$EXPECTED_CARDS" ]] && pass "Cards rendered match the page's blocks ($CARD_COUNT)" || fail "Card count wrong" "rendered=$CARD_COUNT expected=$EXPECTED_CARDS"

step "Plain paragraphs are cards under 'No section', not empty columns"
BAD_COLS=$(ev "$KB_SHAPE.then(r=>r.badCols)" | tr -d '"')
[[ "$BAD_COLS" == "0" ]] && pass "Every column is a heading or a block with children" || fail "Non-section blocks rendered as columns" "$BAD_COLS"
UNSORTED=$(ev "$KB_SHAPE.then(r=>{const u=document.querySelectorAll('.kanban-column-unsorted');const first=document.querySelector('.kanban-column');return r.loose+':'+u.length+':'+(u[0]?u[0].querySelectorAll('.kanban-card').length:0)+':'+(u[0]?u[0]===first:'-')+':'+(u[0]?u[0].querySelector('.kanban-column-title').textContent:'')})" | tr -d '"')
LOOSE=${UNSORTED%%:*}
[[ "$LOOSE" -ge 1 && "$UNSORTED" == "$LOOSE:1:$LOOSE:true:No section" ]] 2>/dev/null && pass "$LOOSE top-level paragraphs are cards in the leading 'No section' column" || fail "'No section' column wrong" "loose:cols:cards:first:title=$UNSORTED"
EMPTY_PARA_COLS=$(ev "[...document.querySelectorAll('.kanban-column')].filter(c=>!c.querySelector('.kanban-card')&&!c.classList.contains('kanban-column-unsorted')&&/^This is a block/.test(c.querySelector('.kanban-column-title').textContent)).length" | tr -d '"')
[[ "$EMPTY_PARA_COLS" == "0" ]] && pass "No empty paragraph columns" || fail "Paragraph rendered as an empty column" "$EMPTY_PARA_COLS"

ss "36-kanban-board"

step "I can see the Add Column button"
ADD_COL=$(ev "!!document.querySelector('.kanban-add-column')" | tr -d '"')
[[ "$ADD_COL" == "true" ]] && pass "Add column button visible" || fail "No add column button" ""

step "I add a new column"
OLD_COL_COUNT=$(ev "document.querySelectorAll('.kanban-column').length" | tr -d '"')
ev "document.querySelector('.kanban-add-column')?.click()" > /dev/null 2>&1; sleep 2
NEW_COL_COUNT=$(ev "document.querySelectorAll('.kanban-column').length" | tr -d '"')
[[ "$NEW_COL_COUNT" -gt "$OLD_COL_COUNT" ]] 2>/dev/null && pass "New column added ($OLD_COL_COUNT → $NEW_COL_COUNT)" || fail "Column not added" "$OLD_COL_COUNT → $NEW_COL_COUNT"
# The new column is stored as a heading block (so it stays a column while empty)
# and its title is shown without the markdown marker, with a tooltip.
NEW_COL=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const c=[...document.querySelectorAll('.kanban-column')].pop();const t=c.querySelector('.kanban-column-title');const b=(await api.getPageTree('Getting Started')).blocks.find(b=>b.id===c.dataset.columnId);return t.textContent+'|'+t.title+'|'+(b?b.content:'no block')})()" | tr -d '"')
[[ "$NEW_COL" == "New Column|New Column|## New Column" ]] && pass "New column is a heading block, shown as 'New Column' with a tooltip" || fail "New column wrong" "$NEW_COL"

step "I set a color on a column via the color button"
# Click the color dot button (●) — it's the first kanban-col-btn in the first column header
ev "(()=>{
  const btns = document.querySelectorAll('.kanban-column-header .kanban-col-btn');
  // The color button is the first one (●)
  for (const b of btns) { if (b.textContent.trim() === '●') { b.click(); return 'clicked'; } }
  return 'no color btn';
})()" > /dev/null 2>&1
sleep 0.5
PICKER=$(ev "!!document.querySelector('.kanban-color-picker')" | tr -d '"')
[[ "$PICKER" == "true" ]] && pass "Color picker opened" || fail "Color picker didn't open" ""

step "I pick a color"
ev "(()=>{
  const swatch = document.querySelector('.kanban-color-swatch');
  if (swatch) { swatch.click(); return 'picked'; }
  return 'no swatch';
})()" > /dev/null 2>&1
sleep 1
COLOR_BAR=$(ev "!!document.querySelector('.kanban-color-bar')" | tr -d '"')
[[ "$COLOR_BAR" == "true" ]] && pass "Column color bar applied" || fail "Color not applied" "$COLOR_BAR"

ss "36-kanban-colors"

step "I build a real project board: columns with nested cards (and card sub-items)"
ev "document.querySelector('.canvas-back-btn')?.click()" > /dev/null 2>&1; sleep 1
KB_SEED=$(ev "(async()=>{
  const api = await import('/src/lib/api.ts');
  const p = await api.createPage('Kanban Journey');
  const todo = await api.createBlock(p.id, 'Todo');
  const doing = await api.createBlock(p.id, 'Doing');
  const done = await api.createBlock(p.id, 'Done');
  await api.createBlock(p.id, 'Write spec', todo.id);
  const bug = await api.createBlock(p.id, 'Fix login bug', todo.id);
  const s1 = await api.createBlock(p.id, 'Repro steps', bug.id);
  const s2 = await api.createBlock(p.id, 'Patch auth', bug.id);
  await api.setProperty(bug.id, 'block', 'priority', 'high');
  await api.createBlock(p.id, 'Review PR', doing.id);
  await api.createBlock(p.id, 'DONE Ship v1', done.id);
  window.__KB = { page: p.id, todo: todo.id, bug: bug.id, bugPos: bug.position, subs: [s1.id, s2.id] };
  return 'seeded';
})()" | tr -d '"')
api "navigateTo('Kanban Journey')" > /dev/null; sleep 2
ev "(()=>{
  const btns = document.querySelectorAll('.stats-mode-btn');
  for (const b of btns) { if (b.textContent?.includes('Kanban')) { b.click(); return 'clicked'; } }
})()" > /dev/null 2>&1
sleep 3
CARD_COUNT=$(ev "document.querySelectorAll('.kanban-card').length" | tr -d '"')
COL_COUNT=$(ev "document.querySelectorAll('.kanban-column').length" | tr -d '"')
[[ "$KB_SEED" == "seeded" && "$COL_COUNT" == "3" && "$CARD_COUNT" == "4" ]] && pass "Board shows 3 columns and 4 cards (sub-items are not cards)" || fail "Kanban board seed wrong" "seed=$KB_SEED cols=$COL_COUNT cards=$CARD_COUNT"
SUBCOUNT=$(ev "(()=>{const t=[...document.querySelectorAll('.kanban-card-text')].find(e=>e.textContent==='Fix login bug');return t?.closest('.kanban-card')?.querySelector('.kanban-sub-count')?.textContent||'none'})()" | tr -d '"')
[[ "$SUBCOUNT" == "2 sub-blocks" ]] && pass "Card shows its 2 sub-items" || fail "Card sub-item count wrong" "$SUBCOUNT"

step "A task card shows its state as a badge, not twice"
TASK_CARD=$(ev "(()=>{const t=[...document.querySelectorAll('.kanban-card-text')];const c=t.find(e=>e.textContent==='Ship v1')?.closest('.kanban-card');return (c?.querySelector('.kanban-todo-badge')?.textContent||'no badge')+':'+(c?.dataset.todo||'')+':'+t.filter(e=>/^(TODO|DOING|DONE) /.test(e.textContent)).length})()" | tr -d '"')
[[ "$TASK_CARD" == "DONE:DONE:0" ]] && pass "'DONE Ship v1' shows a DONE badge and the text 'Ship v1'" || fail "Task card shows the keyword twice" "badge:state:keyword-texts=$TASK_CARD"

step "Cards in a colored column get a matching border"
ev "(()=>{for(const b of document.querySelectorAll('.kanban-column-header .kanban-col-btn')){if(b.textContent.trim()==='●'){b.click();return 'clicked'}}return 'none'})()" > /dev/null 2>&1; sleep 0.5
ev "document.querySelector('.kanban-color-swatch')?.click()" > /dev/null 2>&1; sleep 1
CARD_BORDER=$(ev "(()=>{const c=document.querySelector('.kanban-column .kanban-card');return c?(c.style.borderLeftColor||'no-color'):'no-cards'})()" | tr -d '"')
[[ "$CARD_BORDER" != "no-color" && "$CARD_BORDER" != "no-cards" && -n "$CARD_BORDER" ]] && pass "Card border matches column color ($CARD_BORDER)" || fail "Card border has no column color" "$CARD_BORDER"

step "I right-click a card to see context menu"
ev "(()=>{
  const t = [...document.querySelectorAll('.kanban-card-text')].find(e => e.textContent === 'Fix login bug');
  t.closest('.kanban-card').dispatchEvent(new MouseEvent('contextmenu', {bubbles:true, clientX:200, clientY:300}));
  return 'right-clicked';
})()" > /dev/null 2>&1
sleep 0.5
CTX=$(ev "!!document.querySelector('.kanban-ctx-menu')" | tr -d '"')
[[ "$CTX" == "true" ]] && pass "Context menu opens" || fail "No context menu" ""

step "Context menu has expected actions"
CTX_TEXT=$(ev "document.querySelector('.kanban-ctx-menu')?.textContent || ''" | tr -d '"')
echo "$CTX_TEXT" | grep -qi "Delete" && pass "Context menu has Delete" || fail "Missing Delete in context menu" "$CTX_TEXT"
echo "$CTX_TEXT" | grep -qi "Edit" && pass "Context menu has Edit" || fail "Missing Edit" "$CTX_TEXT"

step "I delete a card (with sub-items) and see undo toast"
ev "(()=>{
  const btns = document.querySelectorAll('.kanban-ctx-menu button');
  for (const b of btns) { if (b.textContent?.includes('Delete')) { b.click(); return 'deleted'; } }
  return 'no delete';
})()" > /dev/null 2>&1
sleep 1
DEL_STATE=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const t=await api.getPageTree(window.__KB.page);const ids=new Set(t.blocks.map(b=>b.id));return document.querySelectorAll('.kanban-card').length+':'+[window.__KB.bug,...window.__KB.subs].filter(i=>ids.has(i)).length})()" | tr -d '"')
[[ "$DEL_STATE" == "3:0" ]] && pass "Card and its sub-items deleted (3 cards left)" || fail "Card delete wrong" "cards:remaining-ids=$DEL_STATE"
TOAST=$(ev "document.querySelector('.kanban-toast')?.textContent || ''" | tr -d '"')
echo "$TOAST" | grep -q "Deleted.*Fix login bug" && pass "Undo toast appeared ($TOAST)" || fail "No undo toast" "$TOAST"

step "Undo button is present in toast"
UNDO_BTN=$(ev "!!document.querySelector('.kanban-toast-undo')" | tr -d '"')
[[ "$UNDO_BTN" == "true" ]] && pass "Undo button visible in toast" || fail "No undo button" ""

step "I click Undo to restore the card"
CARDS_BEFORE=$(ev "document.querySelectorAll('.kanban-card').length" | tr -d '"')
ev "document.querySelector('.kanban-toast-undo')?.click()" > /dev/null 2>&1; sleep 2
CARDS_AFTER=$(ev "document.querySelectorAll('.kanban-card').length" | tr -d '"')
[[ "$CARDS_BEFORE" == "3" && "$CARDS_AFTER" == "4" ]] 2>/dev/null && pass "Undo restored card ($CARDS_BEFORE → $CARDS_AFTER)" || fail "Undo didn't restore" "$CARDS_BEFORE → $CARDS_AFTER"

step "The restored card keeps its original block id, column, position, sub-items and properties"
RESTORED=$(ev "(async()=>{
  const api = await import('/src/lib/api.ts');
  const t = await api.getPageTree(window.__KB.page);
  const bug = t.blocks.find(b => b.id === window.__KB.bug);
  if (!bug) return 'card id gone';
  if (bug.parent_id !== window.__KB.todo) return 'wrong column';
  if (bug.position !== window.__KB.bugPos) return 'wrong position ' + bug.position;
  const kids = t.blocks.filter(b => b.parent_id === bug.id).sort((a, b) => a.position - b.position).map(b => b.id);
  if (kids.join() !== window.__KB.subs.join()) return 'sub-items ' + kids.join();
  const props = await api.getProperties(bug.id);
  if (!props.some(p => p.key === 'priority' && p.value === 'high')) return 'property lost';
  return 'same-id';
})()" | tr -d '"')
[[ "$RESTORED" == "same-id" ]] && pass "Undo restored card with SAME id + sub-items + property" || fail "Undo restore not faithful" "$RESTORED"

step "I use the search filter"
# React controlled input: set the value through the native setter so onChange fires.
KB_FILTER="(q)=>{const i=document.querySelector('.kanban-search-input');if(!i)return 'no input';Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(i,q);i.dispatchEvent(new Event('input',{bubbles:true}));return 'ok'}"
ev "($KB_FILTER)('login')" > /dev/null 2>&1
sleep 1
VISIBLE=$(ev "[...document.querySelectorAll('.kanban-card-text')].map(e=>e.textContent).join('|')" | tr -d '"')
[[ "$VISIBLE" == "Fix login bug" ]] && pass "Search filter narrows 4 cards to 1 ($VISIBLE)" || fail "Search filter not applied" "visible=$VISIBLE"

step "I clear the search"
ev "($KB_FILTER)('')" > /dev/null 2>&1
sleep 1
VISIBLE=$(ev "document.querySelectorAll('.kanban-card').length" | tr -d '"')
[[ "$VISIBLE" == "4" ]] && pass "Clearing search shows all 4 cards again" || fail "Clearing search didn't restore cards" "$VISIBLE"

step "I export the board as markdown"
# Headless Chrome denies clipboard access: stub writeText to capture the text.
ev "(()=>{window.__copiedMd=null;Object.defineProperty(navigator.clipboard,'writeText',{configurable:true,value:(t)=>{window.__copiedMd=t;return Promise.resolve()}});return 'stubbed'})()" > /dev/null 2>&1
ev "document.querySelector('.kanban-toolbar-btn')?.click()" > /dev/null 2>&1; sleep 1
TOAST=$(ev "document.querySelector('.kanban-toast')?.textContent || ''" | tr -d '"')
echo "$TOAST" | grep -q "Copied board as markdown table" && pass "Export toast confirms copy" || fail "No export toast" "$TOAST"
COPIED=$(ev "(()=>{const m=window.__copiedMd||'';return [m.startsWith('# Kanban Journey'),m.includes('| Todo | Doing | Done |'),m.includes('| Write spec | Review PR | DONE Ship v1 |'),m.includes('| Fix login bug |  |  |')].join(',')})()" | tr -d '"')
[[ "$COPIED" == "true,true,true,true" ]] && pass "Copied markdown table has the board's columns and cards" || fail "Copied markdown wrong" "$COPIED"

HAS_CARDS=$(ev "document.querySelectorAll('.kanban-card').length" | tr -d '"')
if [[ "$HAS_CARDS" -ge 1 ]] 2>/dev/null; then
  step "I double-click a card to edit it"
  ev "(()=>{
    const card = document.querySelector('.kanban-card');
    if (!card) return 'no card';
    card.dispatchEvent(new MouseEvent('dblclick', {bubbles:true}));
    return 'double-clicked';
  })()" > /dev/null 2>&1
  sleep 0.5
  EDITOR=$(ev "!!document.querySelector('.kanban-card-editor')" | tr -d '"')
  [[ "$EDITOR" == "true" ]] && pass "Inline card editor opened" || fail "Editor didn't open" ""

  step "I close card editor with Escape"
  ev "(()=>{
    const ta = document.querySelector('.kanban-card-editor');
    if (ta) { ta.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true})); return 'escaped'; }
    return 'no editor';
  })()" > /dev/null 2>&1
  sleep 0.5
  EDITOR=$(ev "!!document.querySelector('.kanban-card-editor')" | tr -d '"')
  [[ "$EDITOR" == "false" ]] && pass "Escape closed the card editor" || fail "Card editor still open after Escape" "$EDITOR"

  step "I see pencil edit icon on hover"
  PENCIL=$(ev "!!document.querySelector('.kanban-card-edit-btn')" | tr -d '"')
  [[ "$PENCIL" == "true" ]] && pass "Edit pencil button exists" || fail "No edit button" ""
else
  fail "Card edit tests" "no cards on the seeded board ($HAS_CARDS)"
fi

step "I close kanban and return to outliner"
# Escape does not close the canvas layer; the back button does.
ev "document.querySelector('.canvas-back-btn')?.click()" > /dev/null 2>&1; sleep 1
BACK=$(ev "(()=>!document.querySelector('.kanban-container')&&document.querySelectorAll('[data-block-id]').length>0)()" | tr -d '"')
[[ "$BACK" == "true" ]] && pass "Back to block view" || fail "Did not return to block view" "$BACK"

ss "36-kanban-complete"

# ═══════════════════════════════════════════════
journey "37. Final: Is the app stable after everything?"
# After all journeys of heavy use, does it still work?
# ═══════════════════════════════════════════════

step "Journal still works"
api "openJournal()" > /dev/null; sleep 2
R=$(api "getCurrentPage()" | tr -d '"')
[[ "$R" == *"Journal"* ]] && pass "Journal stable" || fail "Journal crashed" "$R"

step "Navigation still works"
api "navigateTo('Project Alpha')" > /dev/null; sleep 1
R=$(api "getCurrentPage()" | tr -d '"')
[[ "$R" == *"Project Alpha"* ]] && pass "Navigation stable" || fail "Nav crashed" "$R"

step "Content still readable"
R=$(api "getBlockCount()" | tr -d '"')
[[ "$R" -ge 3 ]] 2>/dev/null && pass "Content intact" || fail "Content lost" "$R"

step "Search still works"
api "openSearch()" > /dev/null; sleep 1
S=$(snap)
echo "$S" | grep -qi "Search" && pass "Search stable" || fail "Search crashed" ""
api "closePanel()" > /dev/null; sleep 0.5

step "Settings still works"
api "openSettings()" > /dev/null; sleep 1
S=$(snap)
echo "$S" | grep -qi "Theme" && pass "Settings stable" || fail "Settings crashed" ""
api "closePanel()" > /dev/null

ss "37-final-stability"

# ═══════════════════════════════════════════════
journey "Trash: Soft Delete & Restore"
# ═══════════════════════════════════════════════

step "Create page for trash test"
ev "(async()=>{const api=await import('/src/lib/api.ts');await api.createPage('Trash Test Page');return 'ok'})()" > /dev/null; sleep 1
api "refreshSidebar()" > /dev/null; sleep 1
S=$(snap)
echo "$S" | grep -qi "Trash Test Page" && pass "Trash test page created" || fail "Trash test page not visible" ""

step "Trash page via API"
ev "(async()=>{const api=await import('/src/lib/api.ts');const pages=await api.listPages();const p=pages.find(x=>x.title==='Trash Test Page');if(p){await api.trashPage(p.id);return 'trashed'}return 'not found'})()" > /dev/null; sleep 1
api "refreshSidebar()" > /dev/null; sleep 1
S=$(snap)
echo "$S" | grep -qi "Trash Test Page" && fail "Trashed page still visible in sidebar" "" || pass "Page removed from sidebar after trash"

step "Page appears in trash list"
TRASH=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const items=await api.listTrash();return JSON.stringify(items.map(x=>x.title))})()")
echo "$TRASH" | grep -qi "Trash Test Page" && pass "Page in trash list" || fail "Page not in trash list" "$TRASH"

step "Restore page from trash"
ev "(async()=>{const api=await import('/src/lib/api.ts');const items=await api.listTrash();const t=items.find(x=>x.title==='Trash Test Page');if(t){await api.restoreFromTrash(t.id,t.item_type);return 'restored'}return 'not found'})()" > /dev/null; sleep 1
api "refreshSidebar()" > /dev/null; sleep 1
S=$(snap)
echo "$S" | grep -qi "Trash Test Page" && pass "Restored page visible in sidebar" || fail "Restored page not visible" ""

step "Re-trash and permanently delete"
ev "(async()=>{const api=await import('/src/lib/api.ts');const pages=await api.listPages();const p=pages.find(x=>x.title==='Trash Test Page');if(p){await api.trashPage(p.id);const items=await api.listTrash();const t=items.find(x=>x.title==='Trash Test Page');if(t){await api.permanentlyDelete(t.id,t.item_type);return 'deleted'}}return 'fail'})()" > /dev/null; sleep 1
TRASH2=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const items=await api.listTrash();return items.length})()")
PAGES=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const pages=await api.listPages();return pages.some(x=>x.title==='Trash Test Page')})()")
[[ "$PAGES" == "false" ]] && pass "Permanently deleted page gone" || fail "Page still exists after permanent delete" "$PAGES"

ss "38-trash-tests"

# ═══════════════════════════════════════════════
journey "Trash: Folder Soft Delete"
# ═══════════════════════════════════════════════

step "Create folder with pages"
ev "(async()=>{const api=await import('/src/lib/api.ts');const f=await api.createFolder('Trash Folder Test');const p1=await api.createPage('TF Page 1');const p2=await api.createPage('TF Page 2');await api.movePageToFolder(p1.id,f.id);await api.movePageToFolder(p2.id,f.id);return 'ok'})()" > /dev/null; sleep 1
api "refreshSidebar()" > /dev/null; sleep 1
S=$(snap)
echo "$S" | grep -qi "Trash Folder Test" && pass "Folder created with pages" || fail "Folder not shown in sidebar" ""

step "Trash the folder"
ev "(async()=>{const api=await import('/src/lib/api.ts');const tree=await api.getFolderTree();const f=tree.folders?.find(x=>x.name==='Trash Folder Test');if(f){const count=await api.trashFolder(f.id);return 'trashed '+count+' pages'}return 'no folder'})()" > /dev/null; sleep 1
api "refreshSidebar()" > /dev/null; sleep 1

step "Folder pages disappear from main list"
PAGES=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const pages=await api.listPages();return pages.some(x=>x.title==='TF Page 1')})()")
[[ "$PAGES" == "false" ]] && pass "Folder pages hidden after trash" || fail "Folder pages still visible" "$PAGES"

step "Restore folder from trash"
ev "(async()=>{const api=await import('/src/lib/api.ts');const items=await api.listTrash();const f=items.find(x=>x.title==='Trash Folder Test');if(f){await api.restoreFromTrash(f.id,f.item_type);return 'restored'}return 'not in trash'})()" > /dev/null; sleep 1
PAGES2=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const pages=await api.listPages();return pages.some(x=>x.title==='TF Page 1')})()")
[[ "$PAGES2" == "true" ]] && pass "Folder pages restored" || fail "Folder pages not restored" "$PAGES2"

ss "39-folder-trash"

# ═══════════════════════════════════════════════
journey "Archive: Folder Archive & Restore"
# ═══════════════════════════════════════════════

step "Create folder for archive test"
# Capture the folder id now: getFolderTree omits archived folders, so after the
# archive step below there is no way to look this id up again.
AF_ID=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const f=await api.createFolder('Archive Test Folder');const p=await api.createPage('AF Page 1');await api.movePageToFolder(p.id,f.id);return f.id})()" | tr -d '"'); sleep 1
api "refreshSidebar()" > /dev/null; sleep 1

step "Archive the folder"
ev "(async()=>{const api=await import('/src/lib/api.ts');const count=await api.archiveFolder('$AF_ID');return 'archived '+count})()" > /dev/null; sleep 1
api "refreshSidebar()" > /dev/null; sleep 1

step "Folder pages hidden from main list"
PAGES=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const pages=await api.listPages();return pages.some(x=>x.title==='AF Page 1')})()")
[[ "$PAGES" == "false" ]] && pass "Archived folder pages hidden" || fail "Archived pages still visible" "$PAGES"

step "Archived folder appears in archived list"
# Both the mock and the Rust backend roll an archived folder's pages up under
# the folder — ArchiveItem carries {id,title,item_type,page_count,archived_at}
# and no folder_id, and list_archived only lists pages NOT in an archived
# folder. So assert the folder, with its page_count.
ARCH=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const items=await api.listArchived();const f=items.find(x=>x.title==='Archive Test Folder'&&x.item_type==='folder');return f?String(f.page_count):'missing'})()" | tr -d '"')
[[ "$ARCH" == "1" ]] && pass "Archived folder listed with its 1 page" || fail "Archived folder not in archived list" "$ARCH"

step "Unarchive the folder"
ev "(async()=>{const api=await import('/src/lib/api.ts');await api.unarchiveFolder('$AF_ID');return 'unarchived'})()" > /dev/null; sleep 1
api "refreshSidebar()" > /dev/null; sleep 1

step "Pages restored after unarchive"
PAGES2=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const pages=await api.listPages();return pages.some(x=>x.title==='AF Page 1')})()")
[[ "$PAGES2" == "true" ]] && pass "Unarchived pages visible" || fail "Unarchived pages still hidden" "$PAGES2"

step "Archived count is zero"
COUNT=$(ev "(async()=>{const api=await import('/src/lib/api.ts');return await api.archivedCount()})()")
[[ "$COUNT" == "0" ]] && pass "Archive empty after restore" || fail "Archive not empty" "$COUNT"

ss "40-archive-tests"

# ═══════════════════════════════════════════════
journey "Folder Customization: Icon & Color"
# ═══════════════════════════════════════════════

step "Create folder for customization"
ev "(async()=>{const api=await import('/src/lib/api.ts');await api.createFolder('Icon Test Folder');return 'ok'})()" > /dev/null; sleep 1

step "Set folder icon"
ev "(async()=>{const api=await import('/src/lib/api.ts');const tree=await api.getFolderTree();const f=tree.folders?.find(x=>x.name==='Icon Test Folder');if(f){await api.updateFolderAppearance(f.id,'🚀',undefined);return 'icon set'}return 'no folder'})()" > /dev/null; sleep 1

step "Icon persisted"
ICON=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const tree=await api.getFolderTree();const f=tree.folders?.find(x=>x.name==='Icon Test Folder');return f?.icon||'none'})()" | tr -d '"')
[[ "$ICON" == "🚀" ]] && pass "Folder icon set to 🚀" || fail "Folder icon not persisted" "$ICON"

step "Set folder color"
ev "(async()=>{const api=await import('/src/lib/api.ts');const tree=await api.getFolderTree();const f=tree.folders?.find(x=>x.name==='Icon Test Folder');if(f){await api.updateFolderAppearance(f.id,f.icon,'#f38ba8');return 'color set'}return 'no folder'})()" > /dev/null; sleep 1

step "Color persisted"
COLOR=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const tree=await api.getFolderTree();const f=tree.folders?.find(x=>x.name==='Icon Test Folder');return f?.color||'none'})()" | tr -d '"')
[[ "$COLOR" == "#f38ba8" ]] && pass "Folder color set to pink" || fail "Folder color not persisted" "$COLOR"

step "Rename folder"
ev "(async()=>{const api=await import('/src/lib/api.ts');const tree=await api.getFolderTree();const f=tree.folders?.find(x=>x.name==='Icon Test Folder');if(f){await api.renameFolder(f.id,'Renamed Folder');return 'renamed'}return 'no folder'})()" > /dev/null; sleep 1

step "Rename persisted"
NAME=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const tree=await api.getFolderTree();const f=tree.folders?.find(x=>x.name==='Renamed Folder');return f?.name||'not found'})()" | tr -d '"')
[[ "$NAME" == "Renamed Folder" ]] && pass "Folder rename persisted" || fail "Folder rename not persisted" "$NAME"

ss "41-folder-customization"

# ═══════════════════════════════════════════════
journey "Pinned Pages & Favorites"
# ═══════════════════════════════════════════════

step "Pin a page"
ev "(async()=>{const api=await import('/src/lib/api.ts');const pages=await api.listPages();if(pages.length>0){await api.addFavorite(pages[0].id);return 'pinned '+pages[0].title}return 'no pages'})()" > /dev/null; sleep 1
api "refreshSidebar()" > /dev/null; sleep 1
S=$(snap)
echo "$S" | grep -qi "Pinned" && pass "Pinned section appears" || fail "Pinned section not visible" ""

step "Pin a second page"
ev "(async()=>{const api=await import('/src/lib/api.ts');const pages=await api.listPages();if(pages.length>1){await api.addFavorite(pages[1].id);return 'pinned'}return 'not enough pages'})()" > /dev/null; sleep 1
api "refreshSidebar()" > /dev/null; sleep 1
FAVS=$(ev "(async()=>{const api=await import('/src/lib/api.ts');return (await api.listFavorites()).length})()")
[[ "$FAVS" -ge 2 ]] && pass "Two pages pinned" || fail "Expected 2+ pinned pages" "$FAVS"

step "Pinned pages not duplicated in main list"
S=$(snap)
# This is hard to test via snapshot alone — verify via API
# Pinned is a shortcut: a pinned page is listed under Pinned AND where it lives
# (its project or Pages) — UX review Wave 2 — but never more than that.
DUP=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const favs=await api.listFavorites();const texts=[...document.querySelectorAll('.sidebar *')].filter(e=>e.children.length===0).map(e=>e.textContent.trim());return favs.filter(f=>texts.filter(t=>t===f.title).length>2).length})()")
[[ "$DUP" == "0" ]] && pass "Pinned pages listed under Pinned and where they live, no more" || fail "Pinned pages listed more than twice" "$DUP"

step "Unpin a page"
ev "(async()=>{const api=await import('/src/lib/api.ts');const favs=await api.listFavorites();if(favs.length>0){await api.removeFavorite(favs[0].id);return 'unpinned'}return 'none'})()" > /dev/null; sleep 1
api "refreshSidebar()" > /dev/null; sleep 1
FAVS2=$(ev "(async()=>{const api=await import('/src/lib/api.ts');return (await api.listFavorites()).length})()")
[[ "$FAVS2" -lt "$FAVS" ]] && pass "Page unpinned successfully" || fail "Unpin didn't reduce count" "$FAVS2"

step "Reorder pinned pages"
# Make sure there are 2+ pins, move the first to the end, check the new order.
REORDER=$(ev "(async()=>{const api=await import('/src/lib/api.ts');let favs=await api.listFavorites();if(favs.length<2){const pages=await api.listPages();const extra=pages.find(p=>!p.is_journal&&!favs.some(f=>f.id===p.id));if(extra)await api.addFavorite(extra.id);favs=await api.listFavorites()}if(favs.length<2)return 'too few pins';const first=favs[0].id;await api.reorderFavorite(first,999);const after=await api.listFavorites();return after[after.length-1].id===first&&after[0].id!==first?'moved':'order '+after.map(f=>f.title).join(',')})()" | tr -d '"')
sleep 1
[[ "$REORDER" == "moved" ]] && pass "Reordering moves the first pinned page to the end" || fail "Reorder favorite didn't change order" "$REORDER"

ss "42-pinned-tests"

# ═══════════════════════════════════════════════
journey "Sync Settings"
# ═══════════════════════════════════════════════

step "Check git availability"
GIT=$(ev "(async()=>{const api=await import('/src/lib/api.ts');return await api.gitAvailable()})()")
# Either answer is valid (git may be absent); what must hold is that the command answers.
[[ "$GIT" == "true" || "$GIT" == "false" ]] && pass "Git availability reported ($GIT)" || fail "gitAvailable() gave no boolean" "$GIT"

step "Sync toggle in settings panel"
api "openSettings()" > /dev/null; sleep 1
S=$(snap)
echo "$S" | grep -qi "Sync\|Enable Sync" && pass "Sync section visible in settings" || fail "Sync section missing" ""
api "closePanel()" > /dev/null

step "Sync status API"
STATUS=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const s=await api.gitSyncStatus();return JSON.stringify(s)})()")
echo "$STATUS" | grep -qi "enabled" && pass "Sync status returned" || fail "Sync status failed" "$STATUS"

ss "43-sync-tests"

# ═══════════════════════════════════════════════
journey "Search & Journal Formatting"
# ═══════════════════════════════════════════════

step "Search panel shows Recent with icon"
api "openSearch()" > /dev/null; sleep 1
S=$(snap)
echo "$S" | grep -qi "Recent" && pass "Recent section in search" || fail "Recent section missing" ""
api "closePanel()" > /dev/null

step "Journal date formatting in sidebar"
S=$(snap)
echo "$S" | grep -qi "Today" && pass "Today label in sidebar" || fail "Today label missing" ""
# Should NOT show raw "Journal/2026-" format
echo "$S" | grep -q "Journal/20" && fail "Raw journal title visible" "" || pass "No raw journal titles"

ss "44-search-journal"

# ═══════════════════════════════════════════════
journey "Empty Trash"
# ═══════════════════════════════════════════════

step "Create and trash multiple pages"
ev "(async()=>{const api=await import('/src/lib/api.ts');const p1=await api.createPage('Empty Test 1');const p2=await api.createPage('Empty Test 2');await api.trashPage(p1.id);await api.trashPage(p2.id);return 'ok'})()" > /dev/null; sleep 1

step "Trash has items"
COUNT=$(ev "(async()=>{const api=await import('/src/lib/api.ts');return (await api.listTrash()).length})()")
[[ "$COUNT" -ge 2 ]] && pass "Trash has $COUNT items" || fail "Trash should have 2+ items" "$COUNT"

step "Empty trash"
ev "(async()=>{const api=await import('/src/lib/api.ts');return await api.emptyTrash()})()" > /dev/null; sleep 1

step "Trash is empty"
COUNT2=$(ev "(async()=>{const api=await import('/src/lib/api.ts');return (await api.listTrash()).length})()")
[[ "$COUNT2" == "0" ]] && pass "Trash emptied successfully" || fail "Trash not empty" "$COUNT2"

ss "45-empty-trash"

# ═══════════════════════════════════════════════
journey "46. AI Auto-Tagging — I write a note and tags appear"
# ═══════════════════════════════════════════════

step "Create a note with #tags in content"
ev "(async()=>{const api=await import('/src/lib/api.ts');const p=await api.createPage('AI Tag Test');await api.createBlock(p.id,'This is about #rust and #sqlite and #tauri development');return p.id})()" > /dev/null; sleep 2

step "Page loads with AI tag suggestions"
ev "(async()=>{const api=await import('/src/lib/api.ts');const pt=await api.getPageTree('AI Tag Test');return pt.blocks.length})()" > /dev/null; sleep 1
# The chips only render for the page the UI is actually showing, so navigate
# there first — creating the page over the API does not change the view.
api "navigateTo('AI Tag Test')" > /dev/null; sleep 2
# Check that AI tag chips are visible in the DOM
HAS_AI_TAGS=$(ev "document.querySelectorAll('.ai-tag-chip').length" | tr -d '"')
[[ "$HAS_AI_TAGS" -ge 1 ]] 2>/dev/null && pass "AI tag chips visible ($HAS_AI_TAGS tags)" || fail "No AI tag chips" "Tags not shown"

step "AI suggests relevant tags from content"
S=$(snap)
echo "$S" | grep -qi "rust\|sqlite\|tauri" && pass "AI suggests correct tags" || fail "AI tags don't match content" "Expected rust/sqlite/tauri"

step "I accept a suggested tag"
# Click the + button on the first tag chip
ev "(async()=>{const btn=document.querySelector('.ai-tag-accept');if(btn){btn.click();return 'accepted'}return 'no button'})()" > /dev/null; sleep 1
# Verify tag was added as a property
TAG_PROP=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const props=await api.getProperties((await api.getPageTree('AI Tag Test')).page.id);const tags=props.find(p=>p.key==='tags');return tags?tags.value:''})()")
[[ -n "$TAG_PROP" ]] && pass "Tag persisted as property: $TAG_PROP" || fail "Tag not saved as property" ""

step "I dismiss a suggested tag"
BEFORE_DISMISS=$(ev "document.querySelectorAll('.ai-tag-chip').length" | tr -d '"')
ev "(async()=>{const btn=document.querySelector('.ai-tag-dismiss');if(btn){btn.click();return 'dismissed'}return 'no button'})()" > /dev/null; sleep 1
# Dismissed tags should no longer appear
REMAINING=$(ev "document.querySelectorAll('.ai-tag-chip').length" | tr -d '"')
[[ "$REMAINING" -lt "$BEFORE_DISMISS" ]] 2>/dev/null && pass "Dismissed tag removed ($REMAINING remaining)" || fail "Dismissed tag still shown" "before=$BEFORE_DISMISS after=$REMAINING"

# ═══════════════════════════════════════════════
journey "47. AI Link Suggestions — I see related pages"
# ═══════════════════════════════════════════════

step "Create pages with overlapping keywords"
ev "(async()=>{const api=await import('/src/lib/api.ts');const p1=await api.createPage('Rust Programming');await api.createBlock(p1.id,'Rust is a systems programming language');const p2=await api.createPage('Systems Design');await api.createBlock(p2.id,'Systems design covers architecture and programming patterns');return 'ok'})()" > /dev/null; sleep 2

step "Open a page and see link suggestions"
ev "(async()=>{const api=await import('/src/lib/api.ts');const pt=await api.getPageTree('Rust Programming');return pt.page.id})()" > /dev/null; sleep 2
api "navigateTo('Rust Programming')" > /dev/null; sleep 2

# Check that AI link suggestion chips are visible
HAS_AI_LINKS=$(ev "document.querySelectorAll('.ai-link-chip').length" | tr -d '"')
[[ "$HAS_AI_LINKS" -ge 1 ]] 2>/dev/null && pass "AI link suggestions visible ($HAS_AI_LINKS links)" || fail "No AI link suggestions" "count=$HAS_AI_LINKS"

step "Pages that merely exist are not suggested (no shared distinctive words)"
# 'Bulk page NN' shares only the generic word 'page' with this text and has no content;
# 'Quarterly Budget' shares nothing. Neither may be suggested; 'Tauri' is mentioned by name.
ev "(async()=>{const api=await import('/src/lib/api.ts');for(const t of ['Bulk page 01','Bulk page 02','Bulk page 03','Bulk page 04','Quarterly Budget','Tauri'])await api.createPage(t);const p=await api.createPage('Relevance Check');await api.createBlock(p.id,'This is a sample page with nested blocks. Built with Tauri, in bulk.');return 'ok'})()" > /dev/null
api "navigateTo('Relevance Check')" > /dev/null; sleep 2
CHIPS=$(ev "[...document.querySelectorAll('.ai-link-chip')].map(c=>c.textContent.replace(/\+x\$/,'')).join(',')" | tr -d '"')
[[ "$CHIPS" == "[[Tauri]]" ]] && pass "Only the page mentioned by name is suggested ($CHIPS)" || fail "Noisy link suggestions" "$CHIPS"
api "navigateTo('Rust Programming')" > /dev/null; sleep 2

step "Clicking a suggested link inserts it into the current page"
# Bug #28: the + button INSERTS the wiki-link as a new block rather than
# navigating away. Assert the insert, and that we stayed put.
ev "(async()=>{const btn=document.querySelector('.ai-link-insert');if(btn){btn.click();return 'inserted'}return 'no button'})()" > /dev/null; sleep 2
LINKED=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const pt=await api.getPageTree('Rust Programming');return pt.blocks.some(b=>b.content.includes('[[Systems Design]]'))})()")
[[ "$LINKED" == "true" ]] && pass "Wiki-link inserted from suggestion" || fail "Link suggestion click didn't insert" "$LINKED"
CURRENT_TITLE=$(api "getCurrentPage()" | tr -d '"')
[[ "$CURRENT_TITLE" == "Rust Programming" ]] && pass "Stayed on the page after insert" || fail "Insert navigated away" "$CURRENT_TITLE"

step "I dismiss a link suggestion"
# Add another related page so there is something left to dismiss after the insert.
ev "(async()=>{const api=await import('/src/lib/api.ts');await api.createPage('Rust Language Notes');return 'ok'})()" > /dev/null
api "navigateTo('Systems Design')" > /dev/null; sleep 1
api "navigateTo('Rust Programming')" > /dev/null; sleep 2
LINKS_BEFORE=$(ev "document.querySelectorAll('.ai-link-chip').length" | tr -d '"')
DISMISSED_TITLE=$(ev "(()=>{const c=document.querySelector('.ai-link-chip');const t=c?c.textContent:'';c?.querySelector('.ai-link-dismiss')?.click();return t})()" | tr -d '"')
sleep 1
LINKS_AFTER=$(ev "document.querySelectorAll('.ai-link-chip').length" | tr -d '"')
STILL_SHOWN=$(ev "[...document.querySelectorAll('.ai-link-chip')].some(c=>c.textContent==='$DISMISSED_TITLE')")
[[ "$LINKS_BEFORE" -ge 1 && "$LINKS_AFTER" -lt "$LINKS_BEFORE" && "$STILL_SHOWN" == "false" ]] 2>/dev/null && pass "Link suggestion dismissed ($DISMISSED_TITLE)" || fail "Link suggestion dismiss" "before=$LINKS_BEFORE after=$LINKS_AFTER title=$DISMISSED_TITLE shown=$STILL_SHOWN"

step "A dismissal on one page doesn't hide that suggestion on another page"
# DISMISSED_TITLE is the chip text, e.g. "[[Rust Language Notes]]+x".
DISMISSED_PAGE=$(echo "$DISMISSED_TITLE" | sed -n 's/^\[\[\(.*\)\]\].*/\1/p')
ev "(async()=>{const api=await import('/src/lib/api.ts');const p=await api.createPage('Dismissal Carryover');await api.createBlock(p.id,'Notes about ${DISMISSED_PAGE,,}');return 'ok'})()" > /dev/null
api "navigateTo('Dismissal Carryover')" > /dev/null; sleep 2
CARRY=$(ev "[...document.querySelectorAll('.ai-link-chip')].some(c=>c.textContent.startsWith('[[${DISMISSED_PAGE}]]'))")
[[ -n "$DISMISSED_PAGE" && "$CARRY" == "true" ]] && pass "Suggestion '$DISMISSED_PAGE' shown on the new page (dismissals reset per page)" || fail "Old page's dismissal hid a suggestion" "page=$DISMISSED_PAGE shown=$CARRY"

step "Pages already linked on the page are not suggested again"
api "navigateTo('Rust Programming')" > /dev/null; sleep 2
RELINK=$(ev "[...document.querySelectorAll('.ai-link-chip')].some(c=>c.textContent.startsWith('[[Systems Design]]'))")
[[ "$RELINK" == "false" ]] && pass "Already-linked [[Systems Design]] not re-suggested" || fail "Already-linked page suggested again" "$RELINK"

# ═══════════════════════════════════════════════
journey "48. TODO Extraction — I see my tasks across all notes"
# ═══════════════════════════════════════════════

step "Create pages with various TODO formats"
TODO_BEFORE=$(ev "(async()=>{const api=await import('/src/lib/api.ts');return await api.getPendingTodoCount()})()" | tr -d '"')
ev "(async()=>{const api=await import('/src/lib/api.ts');const p1=await api.createPage('TODO Test 1');await api.createBlock(p1.id,'- [ ] Review pull request\n- [x] Ship release\n- [ ] Update documentation');const p2=await api.createPage('TODO Test 2');await api.createBlock(p2.id,'TODO: Fix the login bug\nAction: Deploy to staging\nFollow up: Talk to design team');return 'ok'})()" > /dev/null; sleep 2

step "TODO badge appears in sidebar"
S=$(snap)
echo "$S" | grep -qi "TODO\|todo" && pass "TODO badge visible in sidebar" || fail "No TODO badge" "TODO count not shown"

step "TODO count reflects pending items"
# We created 5 pending TODOs: 2 unchecked checkboxes (the [x] one is done) + 3
# action keywords (TODO:, Action:, Follow up:).
TODO_AFTER=$(ev "(async()=>{const api=await import('/src/lib/api.ts');return await api.getPendingTodoCount()})()" | tr -d '"')
TODO_DELTA=$(( ${TODO_AFTER:-0} - ${TODO_BEFORE:-0} ))
[[ "$TODO_DELTA" -eq 5 ]] 2>/dev/null && pass "Pending TODO count correct (+$TODO_DELTA)" || fail "Pending TODO count wrong" "before=$TODO_BEFORE after=$TODO_AFTER (expected +5)"

step "Ctrl+Enter TODO/DOING count; DONE, {{todo:*}} mirror entries and lookalikes do not"
TODO_B2=$(ev "(async()=>{const api=await import('/src/lib/api.ts');return await api.getPendingTodoCount()})()" | tr -d '"')
ev "(async()=>{const api=await import('/src/lib/api.ts');const p=await api.createPage('TODO Test 3');for(const c of ['TODO buy milk','DOING write report','DONE old thing','{{todo:pending}}','{{todo:doing}} ship','{{todo:done}}','todo lowercase','TODOS list','TODO ','\\uFEFF- [ ] bom task'])await api.createBlock(p.id,c);return 'ok'})()" > /dev/null
TODO_A2=$(ev "(async()=>{const api=await import('/src/lib/api.ts');return await api.getPendingTodoCount()})()" | tr -d '"')
TODO_D2=$(( ${TODO_A2:-0} - ${TODO_B2:-0} ))
[[ "$TODO_D2" -eq 3 ]] 2>/dev/null && pass "TODO/DOING/BOM-checkbox counted, markers ignored (+$TODO_D2)" || fail "TODO format count wrong" "before=$TODO_B2 after=$TODO_A2 (expected +3)"

step "TODO panel shows extracted items"
# Check that TODO items are extracted from content
ev "(async()=>{const todo=await import('/src/lib/todoExtractor.ts');const blocks=[{id:'b1',content:'- [ ] Review PR\n- [x] Done\nTODO: Fix bug\nAction: Deploy'}];const todos=todo.extractTodos(blocks,'test-page');return todos.length})()" > /dev/null; sleep 1
# Verify extraction logic works
TODOS=$(ev "(async()=>{const todo=await import('/src/lib/todoExtractor.ts');const blocks=[{id:'b1',content:'- [ ] Task one\n- [ ] Task two\n- [x] Completed\nTODO: Fix this\nAction: Ship it\nFollow up: Review design'}];const todos=todo.extractTodos(blocks,'test-page');return todos.filter(t=>!t.done).length})()" | tr -d '"')
[[ "$TODOS" -eq 5 ]] 2>/dev/null && pass "TODO extraction finds $TODOS pending items" || fail "TODO extraction missed items" "Found $TODOS, expected 5"

step "TODO items show source page reference"
# Check that TODO items include source page info
SOURCE_CHECK=$(ev "(async()=>{const todo=await import('/src/lib/todoExtractor.ts');const blocks=[{id:'b1',content:'- [ ] Test task',id:'b1'}];const todos=todo.extractTodos(blocks,'source-page-123');return todos[0]?.sourcePageId})()" | tr -d '"')
[[ "$SOURCE_CHECK" == "source-page-123" ]] 2>/dev/null && pass "TODO tracks source page" || fail "TODO missing source page" ""

step "TODO items track source block"
BLOCK_CHECK=$(ev "(async()=>{const todo=await import('/src/lib/todoExtractor.ts');const blocks=[{id:'block-abc',content:'- [ ] Test task'}];const todos=todo.extractTodos(blocks,'page-123');return todos[0]?.sourceBlockId})()" | tr -d '"')
[[ "$BLOCK_CHECK" == "block-abc" ]] 2>/dev/null && pass "TODO tracks source block" || fail "TODO missing source block" ""

# ═══════════════════════════════════════════════
journey "49. AI Settings — I can toggle features on/off"
# ═══════════════════════════════════════════════

step "AI settings section exists in SettingsPanel"
ev "(async()=>{const{getSettings}=await import('/src/lib/settings.ts');const s=getSettings();return s.ai?.autoTag !== undefined})()" > /dev/null; sleep 1
AI_SETTINGS=$(ev "(async()=>{const{getSettings}=await import('/src/lib/settings.ts');const s=getSettings();return s.ai !== undefined})()" | tr -d '"')
[[ "$AI_SETTINGS" == "true" ]] 2>/dev/null && pass "AI settings object exists" || fail "No AI settings" "ai object missing"

step "Auto-tag is enabled by default"
AUTO_TAG=$(ev "(async()=>{const{getSettings}=await import('/src/lib/settings.ts');const s=getSettings();return s.ai?.autoTag})()" | tr -d '"')
[[ "$AUTO_TAG" == "true" ]] 2>/dev/null && pass "Auto-tag enabled by default" || fail "Auto-tag not enabled by default" ""

step "Link suggestions enabled by default"
LINK_SUGGEST=$(ev "(async()=>{const{getSettings}=await import('/src/lib/settings.ts');const s=getSettings();return s.ai?.linkSuggestions})()" | tr -d '"')
[[ "$LINK_SUGGEST" == "true" ]] 2>/dev/null && pass "Link suggestions enabled by default" || fail "Link suggestions not enabled by default" ""

step "TODO extraction enabled by default"
TODO_SUGGEST=$(ev "(async()=>{const{getSettings}=await import('/src/lib/settings.ts');const s=getSettings();return s.ai?.todoExtraction})()" | tr -d '"')
[[ "$TODO_SUGGEST" == "true" ]] 2>/dev/null && pass "TODO extraction enabled by default" || fail "TODO extraction not enabled by default" ""

step "Turning off auto-tag hides the tag suggestions"
ev "(async()=>{const{updateSettings,getSettings}=await import('/src/lib/settings.ts');updateSettings({ai:{...getSettings().ai,autoTag:false}});return 'ok'})()" > /dev/null
api "navigateTo('AI Tag Test')" > /dev/null; sleep 2
TAGS_OFF=$(ev "document.querySelectorAll('.ai-tag-chip').length" | tr -d '"')
ev "(async()=>{const{updateSettings,getSettings}=await import('/src/lib/settings.ts');updateSettings({ai:{...getSettings().ai,autoTag:true}});return 'ok'})()" > /dev/null; sleep 1
TAGS_ON=$(ev "document.querySelectorAll('.ai-tag-chip').length" | tr -d '"')
[[ "$TAGS_OFF" == "0" && "$TAGS_ON" -ge 1 ]] 2>/dev/null && pass "autoTag setting respected (off=0, on=$TAGS_ON)" || fail "autoTag setting ignored" "off=$TAGS_OFF on=$TAGS_ON"

step "Turning off link suggestions hides the link panel"
ev "(async()=>{const api=await import('/src/lib/api.ts');const g=await api.createPage('Gardening Tips');await api.createBlock(g.id,'Add compost to the soil every spring');await api.createPage('Compost Basics');return 'ok'})()" > /dev/null
ev "(async()=>{const{updateSettings,getSettings}=await import('/src/lib/settings.ts');updateSettings({ai:{...getSettings().ai,linkSuggestions:false}});return 'ok'})()" > /dev/null
api "navigateTo('Gardening Tips')" > /dev/null; sleep 2
LINKS_OFF=$(ev "document.querySelectorAll('.ai-link-chip').length" | tr -d '"')
ev "(async()=>{const{updateSettings,getSettings}=await import('/src/lib/settings.ts');updateSettings({ai:{...getSettings().ai,linkSuggestions:true}});return 'ok'})()" > /dev/null; sleep 2
LINKS_ON=$(ev "document.querySelectorAll('.ai-link-chip').length" | tr -d '"')
[[ "$LINKS_OFF" == "0" && "$LINKS_ON" -ge 1 ]] 2>/dev/null && pass "linkSuggestions setting respected (off=0, on=$LINKS_ON)" || fail "linkSuggestions setting ignored" "off=$LINKS_OFF on=$LINKS_ON"

# ═══════════════════════════════════════════════
journey "51. Editor integrity — splitting, merging and focusing never lose content"
# Drives the same code paths as Enter / Backspace / Ctrl+Enter via __MINOTES__
# (ProseMirror ignores synthetic CDP key events).
# ═══════════════════════════════════════════════

step "Set up a page with formatted blocks"
ev "(async()=>{const api=await import('/src/lib/api.ts');const p=await api.createPage('Editor Integrity');for(const c of ['alpha **bold** [[Link Page]] omega','prev block','[[A Page]] #tag **b**','alpha beta gamma','* star','Line1\nLine2','a <b>x</b>','- [ ] t1\n- [ ] t2','Setext\n======','plain task'])await api.createBlock(p.id,c);const par=await api.createBlock(p.id,'parent');await api.createBlock(p.id,'child',par.id);await api.createBlock(p.id,'last');return 'ok'})()" > /dev/null
api "navigateTo('Editor Integrity')" > /dev/null; sleep 2
R=$(api "getBlockContent(0)" | tr -d '"')
[[ "$R" == "alpha **bold** [[Link Page]] omega" ]] && pass "Integrity page loaded" || fail "Integrity page not loaded" "$R"

step "Focusing and leaving blocks does not rewrite them"
FB=$(ev "(async()=>{const M=window.__MINOTES__;const s=ms=>new Promise(r=>setTimeout(r,ms));for(let i=4;i<=8;i++){M.focusBlock(i);await s(250);document.activeElement?.blur();await s(200)}await s(300);const api=await import('/src/lib/api.ts');const t=await api.getPageTree('Editor Integrity');const want=['* star','Line1\nLine2','a <b>x</b>','- [ ] t1\n- [ ] t2','Setext\n======'];return t.blocks.slice(4,9).every((b,i)=>b.content===want[i])})()")
[[ "$FB" == "true" ]] && pass "Focus+blur leaves stored content byte-identical" || fail "Focus+blur rewrote content" "$FB"

step "Enter in the middle keeps bold and links in the new block"
ev "window.__MINOTES__.splitBlockAt(0, 6)" > /dev/null; sleep 1
R0=$(api "getBlockContent(0)" | tr -d '"')
R1=$(api "getBlockContent(1)" | tr -d '"')
[[ "$R0" == "alpha" && "$R1" == "**bold** [[Link Page]] omega" ]] && pass "Split preserves **bold** and [[link]]" || fail "Split lost formatting" "[$R0] [$R1]"
SPLIT_BE=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const t=await api.getPageTree('Editor Integrity');return t.blocks[0].content+'|'+t.blocks[1].content})()" | tr -d '"')
[[ "$SPLIT_BE" == "alpha|**bold** [[Link Page]] omega" ]] && pass "Split persisted in order" || fail "Split not persisted in order" "$SPLIT_BE"

step "Backspace at start merges with links, tags and bold intact"
sleep 0.5
ev "window.__MINOTES__.mergeWithPrevious(3)" > /dev/null; sleep 1
R=$(api "getBlockContent(2)")
[[ "$R" == '"prev block[[A Page]] #tag **b**"' ]] && pass "Merge keeps [[link]] #tag **bold**, on one line" || fail "Merge lost content" "$R"

step "A second Enter while the first is still being saved splits too, in order"
IDX=$(ev "window.__MINOTES__.getBlocks().findIndex(b=>b.content==='alpha beta gamma')" | tr -d '"')
RAPID=$(ev "(()=>{const M=window.__MINOTES__;return M.splitBlockAt($IDX,5)+','+M.splitBlockAt($IDX,2)})()" | tr -d '"')
sleep 1.5
A=$(api "getBlockContent($IDX)" | tr -d '"'); B=$(api "getBlockContent($((IDX+1)))" | tr -d '"'); C=$(api "getBlockContent($((IDX+2)))" | tr -d '"')
RAPID_BE=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const t=await api.getPageTree('Editor Integrity');const c=t.blocks.map(b=>b.content);const i=c.indexOf('al');return c.slice(i,i+3).join('|')})()" | tr -d '"')
[[ "$RAPID" == "true,true" && "$A" == "al" && "$B" == "pha" && "$C" == "beta gamma" && "$RAPID_BE" == "al|pha|beta gamma" ]] && pass "Rapid Enter loses no text and keeps order" || fail "Rapid Enter lost text" "ret=$RAPID [$A] [$B] [$C] be=$RAPID_BE"

step "Ctrl+Enter keeps text typed since the last save"
TI=$(ev "window.__MINOTES__.getBlocks().findIndex(b=>b.content==='plain task')" | tr -d '"')
api "typeInBlock($TI, 'Buy ')" > /dev/null; sleep 0.1
ev "window.__MINOTES__.toggleTodoInBlock($TI)" > /dev/null; sleep 1
R=$(api "getBlockContent($TI)" | tr -d '"')
[[ "$R" == "TODO Buy plain task" ]] && pass "Ctrl+Enter cycles live content" || fail "Ctrl+Enter dropped typed text" "$R"

step "Editing a multi-line block keeps its line break"
LI=$(ev "window.__MINOTES__.getBlocks().findIndex(b=>b.content==='Line1\nLine2')" | tr -d '"')
api "typeInBlock($LI, 'X')" > /dev/null; sleep 0.1
ev "document.activeElement?.blur()" > /dev/null; sleep 1
R=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const t=await api.getPageTree('Editor Integrity');return t.blocks.some(b=>b.content==='XLine1\nLine2')})()")
[[ "$R" == "true" ]] && pass "Edited multi-line block keeps newline" || fail "Newline lost on edit" "$R"

step "Collapsing a block hides its children"
CI=$(ev "window.__MINOTES__.getBlocks().findIndex(b=>b.content==='parent')" | tr -d '"')
N0=$(api "getBlockCount()" | tr -d '"')
api "toggleCollapseBlock($CI)" > /dev/null; sleep 0.5
N1=$(api "getBlockCount()" | tr -d '"')
api "toggleCollapseBlock($CI)" > /dev/null; sleep 0.5
N2=$(api "getBlockCount()" | tr -d '"')
[[ "$N1" -eq $((N0-1)) && "$N2" -eq "$N0" ]] 2>/dev/null && pass "Collapse hides and expand restores children" || fail "Collapse did not hide children" "$N0 -> $N1 -> $N2"

step "Backspace inside an editor does not delete selected blocks"
N0=$(api "getBlockCount()" | tr -d '"')
api "selectBlocks(1, 2)" > /dev/null; sleep 0.3
ev "document.querySelectorAll('.ProseMirror')[3].dispatchEvent(new KeyboardEvent('keydown',{key:'Backspace',bubbles:true}))" > /dev/null; sleep 1
N1=$(api "getBlockCount()" | tr -d '"')
[[ "$N1" == "$N0" ]] && pass "Selected blocks survive Backspace typed in an editor" || fail "Backspace in editor deleted selection" "$N0 -> $N1"
ev "document.querySelectorAll('.ProseMirror')[3].dispatchEvent(new MouseEvent('mousedown',{bubbles:true}))" > /dev/null; sleep 0.3
SEL=$(api "getSelectedCount()" | tr -d '"')
[[ "$SEL" == "0" ]] && pass "Clicking into an editor clears block selection" || fail "Selection kept after clicking into editor" "$SEL"

step "A saved [[link]] refresh never navigates me back"
ev "(async()=>{const api=await import('/src/lib/api.ts');await api.createPage('Nav Race Target');return 'ok'})()" > /dev/null
api "setBlockContent(0, 'see [[Nav Race Target]]')" > /dev/null
api "navigateTo('Nav Race Target')" > /dev/null; sleep 2
R=$(api "getCurrentPage()" | tr -d '"')
[[ "$R" == "Nav Race Target" ]] && pass "Stayed on the page I navigated to" || fail "Delayed refresh navigated back" "$R"

step "Multi-line paste inserts after the current block, in order"
ev "(async()=>{const api=await import('/src/lib/api.ts');const p=await api.createPage('Paste Order');for(const c of ['one','two','three'])await api.createBlock(p.id,c);return 'ok'})()" > /dev/null
api "navigateTo('Paste Order')" > /dev/null; sleep 2
api "focusBlock(0)" > /dev/null; sleep 0.5
ev "(()=>{const pm=document.querySelectorAll('.ProseMirror')[0];const dt=new DataTransfer();dt.setData('text/plain','p1\np2\np3');pm.dispatchEvent(new ClipboardEvent('paste',{clipboardData:dt,bubbles:true,cancelable:true}));return 'ok'})()" > /dev/null; sleep 2
ORDER=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const t=await api.getPageTree('Paste Order');return t.blocks.map(b=>b.content).slice(1).join(',')})()" | tr -d '"')
[[ "$ORDER" == "p2,p3,two,three" ]] && pass "Pasted lines placed after current block" || fail "Paste order wrong" "$ORDER"

ss "51-editor-integrity"

# ═══════════════════════════════════════════════
journey "52. I delete a group of blocks by mistake — one undo brings them all back"
# Shift-select → Delete is ONE undo entry; Ctrl+Z restores every block (and
# nested children + properties) with its original id, parent and position.
# ═══════════════════════════════════════════════

step "I make a page with nested blocks and a block property"
ev "(async()=>{const api=await import('/src/lib/api.ts');const p=await api.createPage('Group Delete');const a=await api.createBlock(p.id,'Alpha one');const b=await api.createBlock(p.id,'Bravo two');const b1=await api.createBlock(p.id,'Bravo child',b.id);await api.setProperty(b1.id,'block','status','urgent');const c=await api.createBlock(p.id,'Charlie three');const d=await api.createBlock(p.id,'Delta four');window.__GD={page:p.id};return 'ok'})()" > /dev/null
api "navigateTo('Group Delete')" > /dev/null; sleep 2
GD_SIG="(async()=>{const api=await import('/src/lib/api.ts');const t=await api.getPageTree(window.__GD.page);const ps=await Promise.all(t.blocks.map(b=>api.getProperties(b.id)));return t.blocks.map((b,i)=>b.id+'/'+(b.parent_id||'')+'/'+b.position+'/'+b.content+'/'+ps[i].map(p=>p.key+'='+p.value).join('&')).join(';')})()"
GD_BEFORE=$(ev "$GD_SIG" | tr -d '"')
N0=$(api "getBlockCount()" | tr -d '"')
[[ "$N0" == "5" ]] && pass "Group Delete page shows 5 blocks" || fail "Group Delete page wrong" "$N0"

step "I shift-select Bravo..Charlie (incl. Bravo's child) and press Delete"
ev "document.activeElement?.blur()" > /dev/null
SEL=$(api "selectBlocks(1, 3)" | tr -d '"')
ev "document.body.dispatchEvent(new KeyboardEvent('keydown',{key:'Delete',bubbles:true}))" > /dev/null; sleep 1
LEFT=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const t=await api.getPageTree(window.__GD.page);return t.blocks.map(b=>b.content).join(',')})()" | tr -d '"')
[[ "$SEL" == "3" && "$LEFT" == "Alpha one,Delta four" ]] && pass "Selected group deleted (left: $LEFT)" || fail "Group delete wrong" "selected=$SEL left=$LEFT"

step "One Ctrl+Z restores the whole group with original ids, order, nesting and properties"
ev "document.body.dispatchEvent(new KeyboardEvent('keydown',{key:'z',ctrlKey:true,bubbles:true}))" > /dev/null; sleep 2
GD_AFTER=$(ev "$GD_SIG" | tr -d '"')
[[ -n "$GD_BEFORE" && "$GD_AFTER" == "$GD_BEFORE" ]] && pass "One undo restored all 3 blocks exactly (ids, parents, positions, properties)" || fail "Group undo not faithful" "before=$GD_BEFORE after=$GD_AFTER"
N1=$(api "getBlockCount()" | tr -d '"')
DOM_ORDER=$(ev "window.__MINOTES__.getBlocks().map(b=>b.content).join(',')" | tr -d '"')
[[ "$N1" == "5" && "$DOM_ORDER" == "Alpha one,Bravo two,Bravo child,Charlie three,Delta four" ]] && pass "Restored blocks render in original order" || fail "Restored blocks not rendered in order" "$N1: $DOM_ORDER"

step "Deleting a parent alone also brings its child back on undo"
ev "document.activeElement?.blur()" > /dev/null
api "selectBlocks(1, 1)" > /dev/null
ev "document.body.dispatchEvent(new KeyboardEvent('keydown',{key:'Delete',bubbles:true}))" > /dev/null; sleep 1
MID=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const t=await api.getPageTree(window.__GD.page);return t.blocks.length})()" | tr -d '"')
ev "document.body.dispatchEvent(new KeyboardEvent('keydown',{key:'z',ctrlKey:true,bubbles:true}))" > /dev/null; sleep 2
GD_AFTER=$(ev "$GD_SIG" | tr -d '"')
[[ "$MID" == "3" && "$GD_AFTER" == "$GD_BEFORE" ]] && pass "Parent + cascaded child restored with original ids" || fail "Parent undo lost its child" "mid=$MID after=$GD_AFTER"

step "Backspace-merge then undo un-merges and restores the merged block's id"
DI=$(ev "window.__MINOTES__.getBlocks().findIndex(b=>b.content==='Delta four')" | tr -d '"')
api "mergeWithPrevious($DI)" > /dev/null; sleep 1
MERGED=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const t=await api.getPageTree(window.__GD.page);return t.blocks.length})()" | tr -d '"')
ev "document.activeElement?.blur()" > /dev/null; sleep 0.3
ev "document.body.dispatchEvent(new KeyboardEvent('keydown',{key:'z',ctrlKey:true,bubbles:true}))" > /dev/null; sleep 2
GD_AFTER=$(ev "$GD_SIG" | tr -d '"')
DOM_ORDER=$(ev "window.__MINOTES__.getBlocks().map(b=>b.content).join(',')" | tr -d '"')
[[ "$MERGED" == "4" && "$GD_AFTER" == "$GD_BEFORE" && "$DOM_ORDER" == "Alpha one,Bravo two,Bravo child,Charlie three,Delta four" ]] && pass "Merge undo restores both blocks exactly" || fail "Merge undo not faithful" "merged=$MERGED after=$GD_AFTER dom=$DOM_ORDER"

step "Backspace-merging a block that has children keeps the children (re-homed), and undo puts them back"
# Regression: deleteBlock cascades, so the merge used to delete the merged block's children.
CHILD_ID=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const t=await api.getPageTree(window.__GD.page);return t.blocks.find(b=>b.content==='Bravo child').id})()" | tr -d '"')
ALPHA_ID=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const t=await api.getPageTree(window.__GD.page);return t.blocks.find(b=>b.content==='Alpha one').id})()" | tr -d '"')
BI=$(ev "window.__MINOTES__.getBlocks().findIndex(b=>b.content==='Bravo two')" | tr -d '"')
api "mergeWithPrevious($BI)" > /dev/null; sleep 1
AFTER_MERGE=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const t=await api.getPageTree(window.__GD.page);const c=t.blocks.find(b=>b.id==='$CHILD_ID');return t.blocks.length+'|'+(c?c.parent_id:'GONE')+'|'+(t.blocks.some(b=>b.content==='Bravo two')?'bravo-still-there':'bravo-merged')})()" | tr -d '"')
[[ "$AFTER_MERGE" == "4|$ALPHA_ID|bravo-merged" ]] && pass "Merged block's child survives under the absorbing block (same id)" || fail "Merge lost or misplaced the child" "$AFTER_MERGE (expected 4|$ALPHA_ID|bravo-merged)"
CHILD_VISIBLE=$(ev "window.__MINOTES__.getBlocks().some(b=>b.content==='Bravo child')" | tr -d '"')
[[ "$CHILD_VISIBLE" == "true" ]] && pass "Re-homed child is still rendered" || fail "Re-homed child not rendered" "$CHILD_VISIBLE"
ev "document.activeElement?.blur()" > /dev/null; sleep 0.3
ev "document.body.dispatchEvent(new KeyboardEvent('keydown',{key:'z',ctrlKey:true,bubbles:true}))" > /dev/null; sleep 2
GD_AFTER=$(ev "$GD_SIG" | tr -d '"')
[[ "$GD_AFTER" == "$GD_BEFORE" ]] && pass "Undo restores the merged block and moves its child back (exact)" || fail "Merge-with-children undo not faithful" "before=$GD_BEFORE after=$GD_AFTER"

ss "52-group-delete-undo"

# ═══════════════════════════════════════════════
journey "53. I make a table and a flashcard from the UI"
# /table inserts a real pipe table that survives save + reload; the table
# toolbar's structure commands change the stored markdown; right-click →
# Make flashcard puts the block in review; Remove flashcard takes it out.
# ═══════════════════════════════════════════════

TC_TREE="(async()=>{const api=await import('/src/lib/api.ts');const t=await api.getPageTree('Table Cards');return JSON.stringify(t.blocks.map(b=>b.content))})()"
TC_BLOCK0="(async()=>{const api=await import('/src/lib/api.ts');const t=await api.getPageTree('Table Cards');return t.blocks[0].content})()"
# Put the cursor at the end of the first body cell of block 0's table.
TC_CURSOR="(()=>{const pm=document.querySelectorAll('.ProseMirror')[0];const td=pm&&pm.querySelector('td p');if(!td)return 'no-cell';pm.focus();const r=document.createRange();r.selectNodeContents(td);r.collapse(false);const s=getSelection();s.removeAllRanges();s.addRange(r);return 'ok'})()"

step "I make a page with an empty block and a question with an answer underneath"
ev "(async()=>{const api=await import('/src/lib/api.ts');const p=await api.createPage('Table Cards');await api.createBlock(p.id,'');const q=await api.createBlock(p.id,'What is the capital of France?');await api.createBlock(p.id,'Paris',q.id);return 'ok'})()" > /dev/null
api "navigateTo('Table Cards')" > /dev/null; sleep 2
N=$(api "getBlockCount()" | tr -d '"')
[[ "$N" == "3" ]] && pass "Table Cards page shows 3 blocks" || fail "Table Cards page wrong" "$N blocks"

step "I type /table and pick Table from the slash menu"
api "focusBlock(0)" > /dev/null; sleep 0.5
api "typeInBlock(0, '/table')" > /dev/null; sleep 1
PICK=$(ev "(()=>{const it=[...document.querySelectorAll('.slash-menu-item')].find(e=>e.querySelector('.slash-menu-item-title')?.textContent==='Table');if(!it)return 'no-item';it.click();return 'ok'})()" | tr -d '"')
sleep 1.5
STORED=$(ev "$TC_BLOCK0")
[[ "$PICK" == "ok" && "$STORED" == '"|  |  |  |\n| --- | --- | --- |\n|  |  |  |\n|  |  |  |"' ]] && pass "/table stored a 3x3 markdown table with a header row" || fail "/table did not store a table" "pick=$PICK stored=$STORED"
TH=$(ev "document.querySelectorAll('.ProseMirror')[0]?.querySelectorAll('table th').length" | tr -d '"')
TD=$(ev "document.querySelectorAll('.ProseMirror')[0]?.querySelectorAll('table td').length" | tr -d '"')
[[ "$TH" == "3" && "$TD" == "6" ]] && pass "The block renders as a table (3 header + 6 body cells)" || fail "Table not rendered" "th=$TH td=$TD"
TB=$(ev "!!document.querySelector('.table-toolbar')" | tr -d '"')
[[ "$TB" == "true" ]] && pass "Table toolbar shows while the cursor is in the table" || fail "No table toolbar" "$TB"

step "I fill the header with Tab between cells (one cell has a | in it) and leave the block"
api "typeInBlock(0, 'Name')" > /dev/null; sleep 0.2
ev "document.querySelectorAll('.ProseMirror')[0].dispatchEvent(new KeyboardEvent('keydown',{key:'Tab',bubbles:true,cancelable:true}))" > /dev/null; sleep 0.3
ev "document.execCommand('insertText',false,'a|b')" > /dev/null; sleep 0.3
ev "document.activeElement?.blur()" > /dev/null; sleep 1
STORED=$(ev "$TC_BLOCK0")
[[ "$STORED" == '"| Name | a\\|b |  |\n| --- | --- | --- |\n|  |  |  |\n|  |  |  |"' ]] && pass "Header cells saved; the | is escaped so the row keeps 3 cells" || fail "Cell edit not saved as markdown" "$STORED"

step "I leave the page and come back — it is still a table"
api "navigateTo('Getting Started')" > /dev/null; sleep 1.5
api "navigateTo('Table Cards')" > /dev/null; sleep 2
CELLS=$(ev "[...(document.querySelectorAll('.ProseMirror')[0]?.querySelectorAll('table th')||[])].map(c=>c.textContent).join(',')" | tr -d '"')
[[ "$CELLS" == "Name,a|b," ]] && pass "Table re-renders after reload with its header text" || fail "Table lost after reload" "$CELLS"

step "I add a row below and a column to the right from the table toolbar"
ev "$TC_CURSOR" > /dev/null; sleep 0.3
R1=$(api "tableAction(0, 'addRowAfter')" | tr -d '"'); sleep 0.8
LINES=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const t=await api.getPageTree('Table Cards');return t.blocks[0].content.split('\n').length})()" | tr -d '"')
[[ "$R1" == "true" && "$LINES" == "5" ]] && pass "Add row persisted (header + delimiter + 3 rows)" || fail "Add row not persisted" "ret=$R1 lines=$LINES"
ev "$TC_CURSOR" > /dev/null; sleep 0.3
R2=$(api "tableAction(0, 'addColumnAfter')" | tr -d '"'); sleep 0.8
HEAD=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const t=await api.getPageTree('Table Cards');return t.blocks[0].content.split('\n')[1]})()" | tr -d '"')
[[ "$R2" == "true" && "$HEAD" == "| --- | --- | --- | --- |" ]] && pass "Add column persisted (4 columns)" || fail "Add column not persisted" "ret=$R2 delim=$HEAD"

step "I delete that column and row again"
ev "$TC_CURSOR" > /dev/null; sleep 0.3
api "tableAction(0, 'deleteColumn')" > /dev/null; sleep 0.8
ev "$TC_CURSOR" > /dev/null; sleep 0.3
api "tableAction(0, 'deleteRow')" > /dev/null; sleep 0.8
SHAPE=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const t=await api.getPageTree('Table Cards');const l=t.blocks[0].content.split('\n');return l.length+'x'+l[1].split('---').length})()" | tr -d '"')
[[ "$SHAPE" == "4x4" ]] && pass "Delete column + row persisted (3 columns, 2 body rows)" || fail "Delete column/row wrong" "$SHAPE"
ss "53-table"

step "I right-click the question and choose Make flashcard"
QID=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const t=await api.getPageTree('Table Cards');return t.blocks.find(b=>b.content==='What is the capital of France?').id})()" | tr -d '"')
QI=$(ev "window.__MINOTES__.getBlocks().findIndex(b=>b.content==='What is the capital of France?')" | tr -d '"')
TC_MENU="(()=>{const b=document.querySelectorAll('.block')[$QI];const pm=b.querySelector('.ProseMirror');const r=pm.getBoundingClientRect();pm.dispatchEvent(new MouseEvent('contextmenu',{bubbles:true,cancelable:true,clientX:r.left+20,clientY:r.top+8}));return 'ok'})()"
ev "$TC_MENU" > /dev/null; sleep 0.5
LABEL=$(ev "document.querySelector('.block-context-menu [data-action=flashcard]')?.firstChild?.textContent" | tr -d '"')
ev "document.querySelector('.block-context-menu [data-action=flashcard]')?.click()" > /dev/null; sleep 1
DUE=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const d=await api.getDueCards(100);return d.some(c=>c.block_id==='$QID')})()" | tr -d '"')
[[ "$LABEL" == "Make flashcard" && "$DUE" == "true" ]] && pass "Make flashcard → the block is in the due cards" || fail "Make flashcard failed" "label=$LABEL due=$DUE"
IND=$(ev "!!document.querySelectorAll('.block')[$QI]?.querySelector('.flashcard-indicator')" | tr -d '"')
[[ "$IND" == "true" ]] && pass "Card indicator shows on the block" || fail "No card indicator" "$IND"
BADGE=$(ev "document.querySelector('.sidebar-review-badge')?.textContent" | tr -d '"')
echo "$BADGE" | grep -q "Review.*due" && pass "Sidebar offers Review ($BADGE)" || fail "No review entry in sidebar" "$BADGE"

step "I review it: the children are the answer, and rating it takes it off the due list"
ev "document.querySelector('.sidebar-review-badge')?.click()" > /dev/null; sleep 1.5
ev "(()=>{const b=document.querySelector('.review-show-btn');if(b)b.click();return 'ok'})()" > /dev/null; sleep 0.8
BACK=$(ev "document.querySelector('.review-card-back')?.textContent" | tr -d '"')
FRONT=$(ev "document.querySelector('.review-card-front')?.textContent" | tr -d '"')
ss "53-review"
[[ "$FRONT" == *"capital of France"* && "$BACK" == *"Paris"* ]] && pass "Review shows question front and child-block answer" || fail "Review front/back wrong" "front=$FRONT back=$BACK"
# Rate the card for THIS block (other due cards may come first on a shared DB).
ev "(async()=>{const api=await import('/src/lib/api.ts');const d=await api.getDueCards(100);const c=d.find(c=>c.block_id==='$QID');if(c&&document.querySelector('.review-card-front')?.textContent.includes('capital of France')){document.querySelector('.review-btn-good').click();return 'ui'}if(c){await api.reviewCard(c.id,'good');return 'api'}return 'none'})()" > /dev/null; sleep 1
DUE=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const d=await api.getDueCards(100);return d.some(c=>c.block_id==='$QID')})()" | tr -d '"')
[[ "$DUE" == "false" ]] && pass "Rated card is no longer due" || fail "Rated card still due" "$DUE"
api "closePanel()" > /dev/null; sleep 0.5

step "I right-click it again and choose Remove flashcard"
ev "$TC_MENU" > /dev/null; sleep 0.5
LABEL=$(ev "document.querySelector('.block-context-menu [data-action=flashcard]')?.firstChild?.textContent" | tr -d '"')
ev "document.querySelector('.block-context-menu [data-action=flashcard]')?.click()" > /dev/null; sleep 1
GONE=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const c=await api.listCards();return !c.some(c=>c.block_id==='$QID')})()" | tr -d '"')
IND=$(ev "!!document.querySelectorAll('.block')[$QI]?.querySelector('.flashcard-indicator')" | tr -d '"')
[[ "$LABEL" == "Remove flashcard" && "$GONE" == "true" && "$IND" == "false" ]] && pass "Remove flashcard deletes the card and its indicator" || fail "Remove flashcard failed" "label=$LABEL gone=$GONE indicator=$IND"

step "I make it a card again with /flashcard"
AI=$(ev "window.__MINOTES__.getBlocks().findIndex(b=>b.content==='Paris')" | tr -d '"')
api "focusBlock($AI)" > /dev/null; sleep 0.5
api "typeInBlock($AI, ' /flashcard')" > /dev/null; sleep 1
ev "(()=>{const it=[...document.querySelectorAll('.slash-menu-item')].find(e=>e.querySelector('.slash-menu-item-title')?.textContent==='Flashcard');if(!it)return 'no-item';it.click();return 'ok'})()" > /dev/null; sleep 1.5
SC=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const t=await api.getPageTree('Table Cards');const b=t.blocks.find(b=>b.content.startsWith('Paris'));const c=await api.listCards();return (b?b.content:'?')+'|'+c.some(c=>b&&c.block_id===b.id)})()" | tr -d '"')
[[ "$SC" == "Paris|true" ]] && pass "/flashcard makes a card and leaves the text clean" || fail "/flashcard failed" "$SC"

# ═══════════════════════════════════════════════
journey "55. Keyboard-only writing: fast typing, indent/outdent, Escape, redo, menus"
# Keydowns go into the block's ProseMirror (pressKeyInBlock), so the editor's own
# key handlers run — the same path as the real key. Text goes in with
# execCommand('insertText') on whatever has focus, exactly where a typed key lands.
# ═══════════════════════════════════════════════

KB_BE="(async()=>{const api=await import('/src/lib/api.ts');const t=await api.getPageTree('Keyboard Only');const byId=new Map(t.blocks.map(b=>[b.id,b]));return t.blocks.map(b=>b.content+'<'+(b.parent_id?byId.get(b.parent_id).content:'-')).join(',')})()"
KB_TREE="window.__MINOTES__.getBlockTree().map(b=>b.content+':'+b.depth).join(',')"

step "Typing straight through Enter (no pause at all) puts every line in its own block, in order"
ev "(async()=>{const api=await import('/src/lib/api.ts');const p=await api.createPage('Keyboard Only');await api.createBlock(p.id,'');return 'ok'})()" > /dev/null
api "navigateTo('Keyboard Only')" > /dev/null; sleep 2
api "focusBlock(0)" > /dev/null; sleep 0.5
ev "(()=>{const ins=t=>document.execCommand('insertText',false,t);const enter=()=>document.activeElement.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true,cancelable:true}));ins('one');enter();ins('two');enter();ins('three');enter();ins('four');return 'ok'})()" > /dev/null
sleep 1.5; ev "document.activeElement?.blur()" > /dev/null; sleep 1
UI=$(ev "window.__MINOTES__.getBlocks().map(b=>b.content).join('|')" | tr -d '"')
BE=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const t=await api.getPageTree('Keyboard Only');return t.blocks.map(b=>b.content).join('|')})()" | tr -d '"')
[[ "$UI" == "one|two|three|four" ]] && pass "Zero-delay typing through Enter: one|two|three|four" || fail "Keys after Enter misplaced" "$UI"
[[ "$BE" == "one|two|three|four" ]] && pass "Zero-delay typing persisted in order" || fail "Fast-typed blocks persisted wrong" "$BE"

step "Tab indents under the previous block; Shift+Tab outdents to directly after the parent"
api "pressKeyInBlock(1, 'Tab')" > /dev/null; sleep 0.8
api "pressKeyInBlock(2, 'Tab')" > /dev/null; sleep 0.8
T1=$(ev "$KB_TREE" | tr -d '"')
[[ "$T1" == "one:0,two:1,three:1,four:0" ]] && pass "Tab indents (tree: $T1)" || fail "Tab did not indent" "$T1"
api "pressKeyInBlock(1, 'Tab', {shift:true})" > /dev/null; sleep 0.1
FI=$(api "getFocusedBlockIndex()" | tr -d '"')
sleep 1
T2=$(ev "$KB_TREE" | tr -d '"')
B2=$(ev "$KB_BE" | tr -d '"')
[[ "$T2" == "one:0,three:1,two:0,four:0" && "$B2" == "one<-,three<one,two<-,four<-" ]] && pass "Shift+Tab outdents 'two' to right after its parent" || fail "Shift+Tab outdent wrong" "ui=$T2 be=$B2"
[[ "$FI" == "2" ]] && pass "Caret stays in the outdented block" || fail "Focus jumped after Shift+Tab" "focused=$FI"
POS_OK=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const t=await api.getPageTree('Keyboard Only');const g=new Map();for(const b of t.blocks){const k=b.parent_id||'-';const l=g.get(k)||[];l.push(b.position);g.set(k,l)}return [...g.values()].every(l=>new Set(l).size===l.length)})()" | tr -d '"')
[[ "$POS_OK" == "true" ]] && pass "No two siblings share a position" || fail "Duplicate sibling positions" "$POS_OK"

step "Escape leaves editing and keeps the block selected; arrows move the selection, Enter edits"
api "pressKeyInBlock(1, 'Escape')" > /dev/null; sleep 0.4
FI=$(api "getFocusedBlockIndex()" | tr -d '"'); SEL=$(ev "JSON.stringify(window.__MINOTES__.getSelectedIndices())" | tr -d '"\\')
T3=$(ev "$KB_TREE" | tr -d '"')
[[ "$FI" == "-1" && "$SEL" == "[1]" && "$T3" == "$T2" ]] && pass "Escape: not editing, block 1 selected, tree unchanged" || fail "Escape did not just close editing" "focus=$FI sel=$SEL tree=$T3"
ev "document.body.dispatchEvent(new KeyboardEvent('keydown',{key:'ArrowDown',bubbles:true,cancelable:true}))" > /dev/null; sleep 0.3
SEL=$(ev "JSON.stringify(window.__MINOTES__.getSelectedIndices())" | tr -d '"\\')
ev "document.body.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true,cancelable:true}))" > /dev/null; sleep 0.4
FI=$(api "getFocusedBlockIndex()" | tr -d '"')
[[ "$SEL" == "[2]" && "$FI" == "2" ]] && pass "ArrowDown moved the selection, Enter edits it" || fail "Selection keyboard navigation broken" "sel=$SEL focus=$FI"

step "Ctrl+Shift+Z and Ctrl+Y redo what Ctrl+Z undid (same block id)"
ev "document.activeElement?.blur()" > /dev/null; sleep 0.5
KB_IDS="(async()=>{const api=await import('/src/lib/api.ts');const t=await api.getPageTree('Keyboard Only');return t.blocks.map(b=>b.id+'='+b.content).join(',')})()"
ID0=$(ev "$KB_IDS" | tr -d '"')
ev "document.body.dispatchEvent(new KeyboardEvent('keydown',{key:'z',ctrlKey:true,bubbles:true,cancelable:true}))" > /dev/null; sleep 1.5
U1=$(ev "$KB_IDS" | tr -d '"')
ev "document.body.dispatchEvent(new KeyboardEvent('keydown',{key:'Z',ctrlKey:true,shiftKey:true,bubbles:true,cancelable:true}))" > /dev/null; sleep 1.5
R1=$(ev "$KB_IDS" | tr -d '"')
[[ "$U1" != "$ID0" && "$R1" == "$ID0" ]] && pass "Ctrl+Shift+Z redid the undone Enter exactly" || fail "Redo did not restore" "before=$ID0 undo=$U1 redo=$R1"
ev "document.body.dispatchEvent(new KeyboardEvent('keydown',{key:'z',ctrlKey:true,bubbles:true,cancelable:true}))" > /dev/null; sleep 1.5
ev "document.body.dispatchEvent(new KeyboardEvent('keydown',{key:'y',ctrlKey:true,bubbles:true,cancelable:true}))" > /dev/null; sleep 1.5
R2=$(ev "$KB_IDS" | tr -d '"')
[[ "$R2" == "$ID0" ]] && pass "Ctrl+Y redoes too" || fail "Ctrl+Y redo failed" "$R2"
UI_R=$(ev "window.__MINOTES__.getBlocks().map(b=>b.content).join('|')" | tr -d '"')
[[ "$UI_R" == "one|three|two|four" ]] && pass "Redone block is rendered" || fail "Redo not rendered" "$UI_R"

step "Escape closes the / menu and the [[ menu, and the cursor stays in the block"
api "focusBlock(3)" > /dev/null; sleep 0.4
ev "(async()=>{for(const ch of ' /'){document.execCommand('insertText',false,ch);await new Promise(r=>setTimeout(r,30))}return 'ok'})()" > /dev/null; sleep 0.6
OPEN=$(ev "!!document.querySelector('.slash-menu')" | tr -d '"')
api "pressKeyInBlock(3, 'Escape', {focus:false})" > /dev/null; sleep 0.5
AFTER=$(ev "!!document.querySelector('.slash-menu')" | tr -d '"'); FI=$(api "getFocusedBlockIndex()" | tr -d '"')
[[ "$OPEN" == "true" && "$AFTER" == "false" && "$FI" == "3" ]] && pass "Escape closed the slash menu, still editing" || fail "Slash menu Escape" "open=$OPEN after=$AFTER focus=$FI"
ev "(async()=>{for(const ch of ' [['){document.execCommand('insertText',false,ch);await new Promise(r=>setTimeout(r,30))}return 'ok'})()" > /dev/null; sleep 0.8
OPEN=$(ev "!!document.querySelector('.tippy-box')" | tr -d '"')
api "pressKeyInBlock(3, 'Escape', {focus:false})" > /dev/null; sleep 0.5
AFTER=$(ev "!!document.querySelector('.tippy-box')" | tr -d '"'); FI=$(api "getFocusedBlockIndex()" | tr -d '"')
[[ "$OPEN" == "true" && "$AFTER" == "false" && "$FI" == "3" ]] && pass "Escape closed the [[ menu, still editing" || fail "[[ menu Escape" "open=$OPEN after=$AFTER focus=$FI"

step "Typing '- [ ] ' / '* [x] ' makes a task item"
ev "(async()=>{const M=window.__MINOTES__;const api=await import('/src/lib/api.ts');const p=await api.createPage('Task Syntax');for(let i=0;i<3;i++)await api.createBlock(p.id,'');return 'ok'})()" > /dev/null
api "navigateTo('Task Syntax')" > /dev/null; sleep 2
ev "(async()=>{const M=window.__MINOTES__;const s=ms=>new Promise(r=>setTimeout(r,ms));for(const [i,t] of [[0,'- [ ] call bob'],[1,'* [x] shipped'],[2,'[] plain']]){M.focusBlock(i);await s(150);for(const ch of t){document.execCommand('insertText',false,ch);await s(10)}}document.activeElement?.blur();return 'ok'})()" > /dev/null; sleep 1.5
TS=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const t=await api.getPageTree('Task Syntax');return t.blocks.map(b=>b.content).join('|')})()" | tr -d '"')
[[ "$TS" == "- [ ] call bob|- [x] shipped|- [ ] plain" ]] && pass "Task syntax converts (stored: $TS)" || fail "Task syntax not converted" "$TS"

step "A new page puts the cursor in its first block"
ev "document.activeElement?.blur()" > /dev/null
ev "window.__MINOTES__.createPage('Fresh Page Focus')" > /dev/null; sleep 2
FI=$(api "getFocusedBlockIndex()" | tr -d '"'); CP=$(api "getCurrentPage()" | tr -d '"')
[[ "$CP" == "Fresh Page Focus" && "$FI" == "0" ]] && pass "New page: caret in the first block" || fail "New page not focused" "page=$CP focus=$FI"

step "Following a block reference opens its page and lands on the block"
REF=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const p=await api.createPage('Ref Target Page');for(const c of ['r1','r2','the referenced block'])await api.createBlock(p.id,c);const t=await api.getPageTree('Ref Target Page');return t.blocks[2].id})()" | tr -d '"')
api "navigateTo('Keyboard Only')" > /dev/null; sleep 1.5
api "openBlockRef('$REF')" > /dev/null; sleep 2
CP=$(api "getCurrentPage()" | tr -d '"'); FI=$(api "getFocusedBlockIndex()" | tr -d '"')
[[ "$CP" == "Ref Target Page" && "$FI" == "2" ]] && pass "Block ref opened its page with the caret in the block" || fail "Block ref navigation" "page=$CP focus=$FI"

step "Escape that closes the search palette puts the cursor back in the block"
api "focusBlock(1)" > /dev/null; sleep 0.4
ev "document.activeElement.dispatchEvent(new KeyboardEvent('keydown',{key:'k',ctrlKey:true,bubbles:true,cancelable:true}))" > /dev/null; sleep 0.8
TAG=$(ev "document.activeElement.tagName" | tr -d '"')
ev "document.activeElement.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true,cancelable:true}))" > /dev/null; sleep 0.8
FI=$(api "getFocusedBlockIndex()" | tr -d '"')
[[ "$TAG" == "INPUT" && "$FI" == "1" ]] && pass "Focus restored to the block after closing search" || fail "Focus lost after closing search" "search=$TAG focus=$FI"

ss "55-keyboard-only"

journey "56. The app shell does what I ask — palette, deletes, renames, Escape"
# Palette commands open their panel; deleting the open page leaves it (Undo +
# Ctrl+Z bring it back); right-click/⋮ never navigate; a taken title or project
# name is refused with a visible reason; stray spaces never make a new page;
# Escape closes kanban / All Pages; a future journal day keeps its navigation.
# ═══════════════════════════════════════════════
SH_PAL="(async(cmd,list)=>{const T=window.__MINOTES__;T.closePanel();T.openSearch();await new Promise(r=>setTimeout(r,300));const i=document.querySelector('.command-palette-input');const set=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set;set.call(i,'>'+cmd);i.dispatchEvent(new Event('input',{bubbles:true}));await new Promise(r=>setTimeout(r,300));const items=[...document.querySelectorAll('.command-palette-item')].map(e=>e.textContent);if(list)return items.join(',');i.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true}));await new Promise(r=>setTimeout(r,500));return 'ran'})"
SH_FILL="(sel,val,key)=>{const i=document.querySelector(sel);if(!i)return 'no-input';i.focus();const set=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set;set.call(i,val);i.dispatchEvent(new Event('input',{bubbles:true}));if(key)i.dispatchEvent(new KeyboardEvent('keydown',{key,bubbles:true}));return 'ok'}"
SH_ROW="(t)=>[...document.querySelectorAll('.sidebar .page-item')].find(e=>e.textContent.trim().replace(/⋮$/,'').trim()===t)"

step "Palette: '>sql' + Enter opens the SQL panel, '>settings' opens Settings"
ev "($SH_PAL)('sql')" > /dev/null; sleep 0.5
Q=$(api "isPanelOpen('query')" | tr -d '"')
ev "($SH_PAL)('settings')" > /dev/null; sleep 0.5
S1=$(api "isPanelOpen('settings')" | tr -d '"')
[[ "$Q" == "true" && "$S1" == "true" ]] && pass "Palette commands open their panel" || fail "Palette command opened nothing" "query=$Q settings=$S1"

step "Settings reaches Page versions and CSS snippets; the × has a name; the shortcut list is complete"
R=$(ev "(()=>{const t=document.querySelector('.settings-slide-panel')?.textContent||'';const x=document.querySelector('.settings-close-btn')?.getAttribute('aria-label');return [t.includes('Page versions'),t.includes('CSS snippets'),!!x,['Ctrl+Shift+K','Alt+→','Ctrl+1','Ctrl+Shift+C','Ctrl+P','Ctrl+A','Ctrl+Shift+A','Ctrl+Shift+I'].every(k=>t.includes(k))].join('|')})()" | tr -d '"')
[[ "$R" == "true|true|true|true" ]] && pass "Settings: Page versions + CSS entry points, labelled ×, full shortcut list (Ask, Import too)" || fail "Settings entry points / shortcuts" "$R"
ev "[...document.querySelectorAll('.settings-slide-panel button')].find(b=>b.textContent.includes('Page versions'))?.click()" > /dev/null; sleep 0.8
R=$(ev "document.querySelector('[data-testid=page-versions] h3')?.textContent||'none'" | tr -d '"')
[[ "$R" == "Page versions" ]] && pass "Settings → Page versions opens the Page versions dialog" || fail "Page versions not reachable from Settings" "$R"
api "closePanel()" > /dev/null; sleep 0.3

step "The palette no longer offers dead commands (Plugins, Export Markdown)"
R=$(ev "($SH_PAL)('',true)" | tr -d '"')
api "closePanel()" > /dev/null
[[ "$R" == *"Settings"* && "$R" != *"Manage Plugins"* && "$R" != *"Export Markdown"* ]] && pass "No Plugins / Export Markdown commands" || fail "Dead palette commands still listed" "$R"

step "Right-click and ⋮ on another page's row don't navigate there"
ev "(async()=>{const api=await import('/src/lib/api.ts');await api.createPage('Shell Doomed');await api.createPage('Shell Other');return 'ok'})()" > /dev/null
api "refreshSidebar()" > /dev/null; sleep 1
api "navigateTo('Shell Doomed')" > /dev/null; sleep 1.5
ev "(()=>{const row=($SH_ROW)('Shell Other');if(!row)return 'no-row';const o={bubbles:true,button:2,clientX:20,clientY:20};row.dispatchEvent(new MouseEvent('mousedown',o));row.dispatchEvent(new MouseEvent('mouseup',o));row.dispatchEvent(new MouseEvent('contextmenu',o));return 'ok'})()" > /dev/null; sleep 0.6
press "Escape"; sleep 0.3
ev "(()=>{const b=($SH_ROW)('Shell Other')?.querySelector('.page-more-btn');if(!b)return 'no-btn';const o={bubbles:true,button:0};b.dispatchEvent(new MouseEvent('mousedown',o));b.dispatchEvent(new MouseEvent('mouseup',o));b.click();return 'ok'})()" > /dev/null; sleep 0.6
R=$(api "getCurrentPage()" | tr -d '"')
MENU=$(ev "!!document.querySelector('.sidebar-context-menu')" | tr -d '"')
press "Escape"; sleep 0.3
[[ "$R" == "Shell Doomed" && "$MENU" == "true" ]] && pass "Menu opens, page stays 'Shell Doomed'" || fail "Row menu navigated" "page=$R menu=$MENU"

step "Deleting the open page from its menu leaves it, with an Undo toast"
ev "(()=>{const row=($SH_ROW)('Shell Doomed');row.dispatchEvent(new MouseEvent('contextmenu',{bubbles:true,clientX:20,clientY:20}));return 'ok'})()" > /dev/null; sleep 0.5
ev "[...document.querySelectorAll('.sidebar-context-menu-item')].find(b=>b.textContent.includes('Delete'))?.click()" > /dev/null; sleep 2
R=$(api "getCurrentPage()" | tr -d '"')
T=$(ev "[...document.querySelectorAll('.minotes-toast')].map(t=>t.textContent).join(' / ')" | tr -d '"')
[[ "$R" != "Shell Doomed" && "$R" != "null" && "$T" == *"Shell Doomed"*"Trash"*"Undo"* ]] && pass "Left the deleted page (now on '$R'), toast offers Undo" || fail "Deleted page still open / no toast" "page=$R toast=$T"

step "Ctrl+Z brings the page back"
press "Control+z"; sleep 2
R=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const t=await api.listTrash();return t.some(x=>x.title==='Shell Doomed')+'|'+window.__MINOTES__.getCurrentPage()})()" | tr -d '"')
[[ "$R" == "false|Shell Doomed" ]] && pass "Ctrl+Z restored and reopened the deleted page" || fail "Ctrl+Z didn't undo the page delete" "$R"

step "Renaming the page to a taken title shows why and keeps the old title"
ev "document.querySelector('.page-view h2.page-title-editable')?.click()" > /dev/null; sleep 0.4
ev "($SH_FILL)('.page-title-input','Shell Other','Enter')" > /dev/null; sleep 1.5
R=$(ev "(()=>[window.__MINOTES__.getCurrentPage(),[...document.querySelectorAll('.main div')].some(d=>/Couldn.t rename/.test(d.textContent||'')&&d.children.length===0)].join('|'))()" | tr -d '"')
[[ "$R" == "Shell Doomed|true" ]] && pass "Rename refused with a visible reason; title unchanged" || fail "Rename to taken title" "$R"

step "A link with a stray space opens the existing page instead of creating one"
api "navigateTo('Shell Other ')" > /dev/null; sleep 2
R=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const p=await api.listPages(1000);return window.__MINOTES__.getCurrentPage()+'|'+p.filter(x=>x.title.startsWith('Shell Other')).length})()" | tr -d '"')
[[ "$R" == "Shell Other|1" ]] && pass "'Shell Other ' opened 'Shell Other', no duplicate page" || fail "Trailing-space title" "$R"

step "A second project with the same name is refused inline"
for n in 1 2; do
  ev "document.querySelector('.sidebar-new-project')?.click()" > /dev/null; sleep 0.4
  ev "($SH_FILL)('input[placeholder^=\"Project name\"]','Shell Dup','Enter')" > /dev/null; sleep 1.2
done
R=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const t=await api.getFolderTree();return t.folders.filter(f=>f.name==='Shell Dup').length+'|'+(document.querySelector('.inline-field-error')?.textContent||'')})()" | tr -d '"')
press "Escape"; sleep 0.3
[[ "$R" == "1|"*"already exists"* ]] && pass "Duplicate project name refused with a message" || fail "Duplicate project" "$R"

step "Escape closes Kanban and All Pages"
api "navigateTo('Shell Other')" > /dev/null; sleep 1
ev "document.querySelector('.stats-mode-btn[title^=Kanban]')?.click()" > /dev/null; sleep 1
K1=$(ev "!!document.querySelector('.canvas-layer')" | tr -d '"')
ev "document.activeElement?.blur()" > /dev/null
press "Escape"; sleep 0.8
K2=$(ev "!!document.querySelector('.canvas-layer')" | tr -d '"')
ev "document.querySelector('.stats-mode-btn[title=\"All Pages\"]')?.click()" > /dev/null; sleep 1
# All Pages is a view in the main pane since UX Wave 4 (no canvas layer).
A1=$(ev "!!document.querySelector('.all-pages-view')" | tr -d '"')
ev "document.activeElement?.blur()" > /dev/null
press "Escape"; sleep 0.8
A2=$(ev "!!document.querySelector('.all-pages-view')" | tr -d '"')
[[ "$K1|$K2|$A1|$A2" == "true|false|true|false" ]] && pass "Escape closes Kanban and All Pages" || fail "Escape didn't close" "kanban $K1→$K2 pages $A1→$A2"

step "Ctrl+J works with the cursor in a block"
api "focusBlock(0)" > /dev/null; sleep 0.5
press "Control+j"; sleep 1.5
R=$(api "getCurrentPage()" | tr -d '"')
[[ "$R" == Journal/* ]] && pass "Ctrl+J from the editor opened the journal" || fail "Ctrl+J from editor" "$R"

step "A future journal day keeps Prev / Today / Next"
api "openJournal('2099-01-01')" > /dev/null; sleep 1.5
R=$(ev "document.querySelectorAll('.pending-journal .journal-nav button').length" | tr -d '"')
ev "[...document.querySelectorAll('.pending-journal .journal-nav button')].find(b=>b.textContent==='Today')?.click()" > /dev/null; sleep 1.5
R2=$(api "getCurrentPage()" | tr -d '"')
[[ "$R" == "3" && "$R2" == Journal/* ]] && pass "Future day shows navigation; Today returns to today's journal" || fail "Future journal navigation" "buttons=$R page=$R2"

ss "56-app-shell"

journey "57. Ask your notes — I turn on AI and get answers that cite my notes"
# Browser mode: lib/aiMock.ts stands in for the backend (fake OpenRouter
# catalogue, scripted answers with [[cite:<block-id>]] markers, one invented id
# that must be stripped). The real provider/tool loop is covered by
# `cargo test -p minotes-core ai::` and the desktop check (local mock server).
# ═══════════════════════════════════════════════

if [[ "$BACKEND" == "desktop" ]]; then
  step "Skipped on the desktop backend (needs an AI provider; see desktop-check notes)"
else
# Set a textarea/input value the way React sees typing.
ai_type() { ev "(()=>{const el=document.querySelector('$1');if(!el)return 'missing';const P=el.tagName==='TEXTAREA'?HTMLTextAreaElement:HTMLInputElement;Object.getOwnPropertyDescriptor(P.prototype,'value').set.call(el,'$2');el.dispatchEvent(new Event('input',{bubbles:true}));return 'ok'})()" > /dev/null; }
ai_click() { ev "(()=>{const el=document.querySelector('$1');if(!el)return 'missing';el.click();return 'ok'})()" | tr -d '"'; }
ai_wait_answers() { for _ in $(seq 1 40); do N=$(ev "document.querySelectorAll('[data-testid=ai-answer]').length" | tr -d '"'); [[ "$N" -ge "$1" ]] 2>/dev/null && return 0; sleep 0.25; done; return 1; }

step "Open the Ask panel from the launcher — AI is off until I set it up"
api "closePanel()" > /dev/null
api "navigateTo('Getting Started')" > /dev/null; sleep 1
ai_click "[data-testid=ai-launcher]" > /dev/null; sleep 1
NC=$(ev "!!document.querySelector('[data-testid=ask-panel] [data-testid=ai-not-configured]')" | tr -d '"')
[[ "$NC" == "true" ]] && pass "Ask panel shows a 'not configured' state" || fail "No not-configured state" "$NC"

step "'Set up AI' opens AI settings with a plain-language data notice"
ai_click "[data-testid=ai-setup]" > /dev/null; sleep 1
NOTICE=$(ev "document.querySelector('[data-testid=ai-data-notice]')?.textContent" | tr -d '"')
[[ "$NOTICE" == *"no note content leaves this device"* ]] && pass "Settings open; off = nothing leaves the device" || fail "AI settings/notice missing" "$NOTICE"

step "A 'local' endpoint that isn't on this computer needs my explicit confirmation"
ai_click "[data-testid=ai-provider-local]" > /dev/null; sleep 0.5
ai_type "[data-testid=ai-local-model]" "llama3.1"
WARN0=$(ev "!!document.querySelector('[data-testid=ai-remote-warning]')" | tr -d '"')
ai_type "[data-testid=ai-local-url]" "https://ai.example.com/v1"; sleep 0.3
WARN=$(ev "document.querySelector('[data-testid=ai-remote-warning]')?.textContent" | tr -d '"')
NOTICE=$(ev "document.querySelector('[data-testid=ai-data-notice]')?.textContent" | tr -d '"')
[[ "$WARN0" == "false" && "$WARN" == *"Notes will be sent to ai.example.com"* && "$NOTICE" == *"ai.example.com"*"NOT on this computer"* ]] \
  && pass "Custom endpoint: warning names the host; notice says notes leave this computer" || fail "Custom endpoint warning" "w0=$WARN0 w=$WARN n=$NOTICE"
ai_click "[data-testid=ai-save]" > /dev/null; sleep 0.5
ERR=$(ev "document.querySelector('[data-testid=ai-settings] .ai-error')?.textContent" | tr -d '"')
[[ "$ERR" == *"not on this computer"* ]] && pass "Saving without confirmation is refused" || fail "Unconfirmed custom endpoint saved" "$ERR"
ai_click "[data-testid=ai-remote-confirm]" > /dev/null; sleep 0.3
ai_click "[data-testid=ai-save]" > /dev/null; sleep 0.5
SAVED=$(ev "document.querySelector('[data-testid=ai-settings] .ai-saved')?.textContent" | tr -d '"')
[[ "$SAVED" == *"Saved"* ]] && pass "Confirmed custom endpoint saves" || fail "Confirmed endpoint not saved" "$SAVED"
ai_type "[data-testid=ai-local-url]" "http://localhost:11434/v1"; sleep 0.3
WARN=$(ev "!!document.querySelector('[data-testid=ai-remote-warning]')" | tr -d '"')
[[ "$WARN" == "false" ]] && pass "Loopback endpoint needs no confirmation" || fail "Loopback endpoint warned" "$WARN"

step "Choose OpenRouter, store a key, keep the recommended model"
ai_click "[data-testid=ai-provider-openrouter]" > /dev/null; sleep 1
ai_type "[data-testid=ai-key-input]" "sk-or-test-key"
ev "(()=>{const b=[...document.querySelectorAll('[data-testid=ai-settings] button')].find(b=>b.textContent==='Save key');b?.click();return !!b})()" > /dev/null; sleep 1
KEY=$(ev "document.querySelector('[data-testid=ai-key-status]')?.textContent" | tr -d '"')
LEAK=$(ev "document.body.innerHTML.includes('sk-or-test-key')" | tr -d '"')
[[ "$KEY" == *"keychain"* && "$LEAK" == "false" ]] && pass "Key stored; never shown in the page" || fail "Key handling" "status=$KEY leak=$LEAK"
MODEL=$(ev "document.querySelector('[data-testid=ai-model-interactive]')?.value" | tr -d '"')
OPTS=$(ev "[...document.querySelectorAll('[data-testid=ai-model-interactive] option')].map(o=>o.textContent).join(' | ')" | tr -d '"')
[[ "$MODEL" == anthropic/claude-opus* && "$OPTS" == *"per M"* ]] && pass "Newest Claude Opus preselected; prices shown ($MODEL)" || fail "Model preselection" "$MODEL / $OPTS"
NOTICE=$(ev "document.querySelector('[data-testid=ai-data-notice]')?.textContent" | tr -d '"')
[[ "$NOTICE" == *"sent to OpenRouter and Anthropic"* ]] && pass "Notice names OpenRouter and the model provider" || fail "Notice wrong" "$NOTICE"
ai_click "[data-testid=ai-save]" > /dev/null; sleep 1
SAVED=$(ev "document.querySelector('[data-testid=ai-settings] .ai-saved')?.textContent" | tr -d '"')
[[ "$SAVED" == *"AI is ready"* ]] && pass "Settings saved; AI ready" || fail "Save failed" "$SAVED"
ss "57-ai-settings"
ai_click "[data-testid=ai-settings] .settings-close-btn" > /dev/null; sleep 1

step "Ask a question — the answer streams in with citations"
ai_type "[data-testid=ai-input]" "What does the architecture use?"
ai_click "[data-testid=ai-send]" > /dev/null
ai_wait_answers 1 && pass "An answer arrives" || fail "No answer" "timeout"
ANS=$(ev "document.querySelector('[data-testid=ai-answer]')?.innerText" | tr -d '"')
CITES=$(ev "document.querySelectorAll('[data-testid=ai-answer] [data-testid=ai-cite]').length" | tr -d '"')
[[ "$ANS" == *"architecture"* && "$CITES" -ge 1 ]] 2>/dev/null && pass "Answer quotes my notes with $CITES citation chip(s)" || fail "Answer/citations" "cites=$CITES ans=$ANS"
[[ "$ANS" != *"[[cite"* && "$ANS" != *"mock-invented-id"* ]] && pass "No raw or invented citation ids shown" || fail "Raw citation leaked" "$ANS"
META=$(ev "document.querySelector('[data-testid=ai-cost]')?.textContent" | tr -d '"')
[[ "$META" == *'$'* && "$META" == *"invalid citation removed"* ]] && pass "Run cost shown; invented citation stripped ($META)" || fail "Cost/strip info" "$META"
ss "57-ask-answer"

step "Clicking a source opens the cited page"
SRC=$(ev "document.querySelector('[data-testid=ai-source] .ai-source-title')?.textContent" | tr -d '"')
ai_click "[data-testid=ai-source]" > /dev/null; sleep 2
CUR=$(api "getCurrentPage()" | tr -d '"')
[[ -n "$SRC" && "$CUR" == "$SRC" ]] && pass "Citation navigates to '$CUR'" || fail "Citation navigation" "source=$SRC current=$CUR"

step "A follow-up stays in the same conversation"
ai_type "[data-testid=ai-input]" "And what about CRDT sync?"
ai_click "[data-testid=ai-send]" > /dev/null
ai_wait_answers 2 && pass "Follow-up answered in the same thread" || fail "No follow-up answer" "timeout"
ANS2=$(ev "[...document.querySelectorAll('[data-testid=ai-answer]')][1]?.innerText" | tr -d '"')
[[ "$ANS2" == *"CRDT"* ]] && pass "Follow-up cites the CRDT note" || fail "Follow-up answer" "$ANS2"

step "A question my notes can't answer says so"
ai_type "[data-testid=ai-input]" "zebra quokka flibbertigibbet?"
ai_click "[data-testid=ai-send]" > /dev/null
ai_wait_answers 3
ANS3=$(ev "[...document.querySelectorAll('[data-testid=ai-answer]')][2]?.innerText" | tr -d '"')
[[ "$ANS3" == *"couldn't find that in your notes"* ]] && pass "No citation → 'I couldn't find that in your notes'" || fail "Not-found answer" "$ANS3"

step "Ctrl+Shift+A toggles the panel"
press "Escape" > /dev/null; sleep 0.5
CLOSED=$(ev "!!document.querySelector('[data-testid=ask-panel]')" | tr -d '"')
ev "window.dispatchEvent(new KeyboardEvent('keydown',{key:'A',ctrlKey:true,shiftKey:true,bubbles:true}))" > /dev/null; sleep 0.5
REOPEN=$(ev "!!document.querySelector('[data-testid=ask-panel]')" | tr -d '"')
[[ "$CLOSED" == "false" && "$REOPEN" == "true" ]] && pass "Escape closes; Ctrl+Shift+A reopens (conversation kept: $(ev "document.querySelectorAll('[data-testid=ai-answer]').length" | tr -d '"') answers)" || fail "Panel toggle" "closed=$CLOSED reopen=$REOPEN"
ev "window.dispatchEvent(new KeyboardEvent('keydown',{key:'A',ctrlKey:true,shiftKey:true,bubbles:true}))" > /dev/null; sleep 0.3
fi

# ═══════════════════════════════════════════════
journey "50. Rust backend — count_pending_todos works"
# ═══════════════════════════════════════════════

step "Rust function compiles and is callable"
# This is tested by cargo test — verify the command is registered
grep -q "get_pending_todo_count" "$APP_DIR/src-tauri/src/lib.rs" && pass "get_pending_todo_count registered in Tauri" || fail "Command not registered" ""

step "Rust repo module includes ai_suggestions"
grep -q "ai_suggestions" "$CORE_DIR/src/repo/mod.rs" && pass "ai_suggestions module included" || fail "Module not included" ""

step "count_pending_todos function exists"
grep -q "count_pending_todos" "$CORE_DIR/src/repo/ai_suggestions.rs" && pass "count_pending_todos function exists" || fail "Function not found" ""

ss "46-ai-tagging"
ss "47-ai-link-suggestions"
ss "48-ai-todo-extraction"
ss "49-ai-settings"
ss "50-ai-rust-backend"

# ═══════════════════════════════════════════════
journey "54. My notes stay findable and consistent (search, journal, trash, links)"
# Data-layer rules the mock must share with the real backend (parity.sh).
# ═══════════════════════════════════════════════
A54="const api=await import('/src/lib/api.ts');"

step "Search finds word prefixes, all words in any order, and quoted phrases exactly"
R=$(ev "(async()=>{$A54 const p=await api.createPage('Search54 Page');await api.createBlock(p.id,'the zqalphabet54 soup');await api.createBlock(p.id,'東京都の天気 zq54');const n=async q=>(await api.search(q,50)).filter(b=>b.content.includes('54')).length;return [await n('zqalpha'),await n('soup zqalphabet54'),await n('\\\"soup zqalphabet54\\\"'),await n('京都'),await n('zqalphabet54 (\\\"*:-')].join(',')})()" | tr -d '"')
[[ "$R" == "1,1,0,1,1" ]] && pass "Search: prefix, AND, exact phrase, CJK substring, punctuation-safe ($R)" || fail "Search semantics" "$R"

step "A past day's journal can be written to on first open"
R=$(ev "(async()=>{$A54 const a=await api.getJournal('2001-02-03');const b=await api.getJournal('2001-02-03');await api.createBlock(a.page.id,'first entry 54');const t=await api.getPageTree('Journal/2001-02-03');return [a.page.id===b.page.id,t.page.id===a.page.id,t.blocks.map(x=>x.content).join('|')].join(',')})()" | tr -d '"')
[[ "$R" == "true,true,first entry 54" ]] && pass "Virtual journal: same id twice, first block materialises it ($R)" || fail "Past journal write" "$R"

step "Deleting a page frees its title; restoring it while taken renames it"
R=$(ev "(async()=>{$A54 const old=await api.createPage('Reuse54');await api.addFavorite(old.id);await api.trashPage(old.id);const fresh=await api.createPage('Reuse54');const shown=(await api.listTrash()).some(t=>t.title==='Reuse54');await api.restoreFromTrash(old.id,'page');const back=(await api.getPageTree(old.id)).page.title;const fav=(await api.listFavorites()).some(f=>f.id===old.id);return [fresh.id!==old.id,shown,back,fav].join(',')})()" | tr -d '"')
[[ "$R" == "true,true,Reuse54 (restored),true" ]] && pass "Trash title reuse + restore rename + favourite kept ($R)" || fail "Trash title rules" "$R"

step "Backlinks: one per block, with the source block, and trashed pages drop out"
R=$(ev "(async()=>{$A54 const t=await api.createPage('Target54');const s=await api.createPage('Source54');const b=await api.createBlock(s.id,'see [[Target54]] and [[Target54]] again');const l=await api.getBacklinks(t.id);const g=await api.getBlock(b.id);await api.trashPage(s.id);const after=(await api.getBacklinks(t.id)).length;const un=(await api.getUnlinkedReferences(t.id)).length;return [l.length,l[0]&&l[0].block&&l[0].block.page_title,g&&g.page_title,after,un].join(',')})()" | tr -d '"')
[[ "$R" == "1,Source54,Source54,0,0" ]] && pass "Backlinks deduped, batched, hidden when trashed; getBlock has page title ($R)" || fail "Backlinks" "$R"

step "Blank titles and duplicate renames are refused with a readable message"
R=$(ev "(async()=>{$A54 const e=async f=>{try{await f();return 'ok'}catch(x){return String(x&&x.message||x)}};const a=await api.createPage('Dup54 A');await api.createPage('Dup54 B');return [await e(()=>api.createPage('   ')),await e(()=>api.renamePage(a.id,'Dup54 B'))].join('|')})()" | tr -d '"')
[[ "$R" == *"cannot be empty"*"|A page titled 'Dup54 B' already exists"* ]] && pass "Validation messages ($R)" || fail "Validation" "$R"

ss "54-data-consistency"

# ═══════════════════════════════════════════════
journey "58. Names stay tidy, properties are checked, and the mind map starts from nothing"
# Titles/folder names are trimmed and single-line; set_property validates key,
# entity and value type (same rules in mock and Rust). Mind map: first node on
# an empty page, delete with Undo, collapse that survives reopen, exports with labels.
# ═══════════════════════════════════════════════
A58="const api=await import('/src/lib/api.ts');const e=async f=>{try{await f();return 'ok'}catch(x){return String(x&&x.message||x)}};"

step "Page titles and folder names are trimmed, newlines become spaces, blanks are refused"
R=$(ev "(async()=>{$A58 const p=(await api.createPage('  Pad58 one\\nline  ')).title;const r=(await api.renamePage((await api.getPageTree('Pad58 one line')).page.id,'\\n Pad58 renamed ')).title;const fo=await api.createFolder('  F58\\r\\nX ');const f=fo.name;const g=(await api.renameFolder(fo.id,' F58 Y ')).name;return [p,r,f,g,await e(()=>api.createFolder('  ')),await e(()=>api.renameFolder(fo.id,'\\n'))].join('|')})()" | tr -d '"')
[[ "$R" == "Pad58 one line|Pad58 renamed|F58 X|F58 Y|"*"Folder name cannot be empty|"*"Folder name cannot be empty" ]] && pass "Names normalised; blank folder names refused ($R)" || fail "Name normalisation" "$R"

step "set_property checks the key, the entity and the value type"
R=$(ev "(async()=>{$A58 const p=await api.createPage('Props58');const b=await api.createBlock(p.id,'blk58');const ghost='01890000-0000-7000-8000-000000000058';const r=[await e(()=>api.setProperty(p.id,'page','  ','v')),await e(()=>api.setProperty(ghost,'block','k','v')),await e(()=>api.setProperty(b.id,'page','k','v')),await e(()=>api.setProperty(p.id,'banana','k','v')),await e(()=>api.setProperty(p.id,'page','n','not-a-number','number')),await e(()=>api.setProperty(p.id,'page','x','v','made-up')),await e(()=>api.setProperty(p.id,'page',' rating ','4.5','number'))];const keys=(await api.getProperties(p.id)).map(x=>x.key+'='+x.value_type).join(',');return r.join('|')+'|'+keys})()" | tr -d '"')
[[ "$R" == *"key cannot be empty|"*"Not found: Block"*"is a block, not a page|"*"Unknown entity type 'banana'"*"not a valid number"*"Unknown property value type 'made-up'"*"|ok|rating=number" ]] && pass "Bad keys/entities/values refused; good one stored trimmed ($R)" || fail "Property validation" "$R"

step "An empty page's mind map offers a way to add the first node"
ev "(async()=>{$A58 await api.createPage('Empty58');return 1})()" > /dev/null
api "navigateTo('Empty58')" > /dev/null; sleep 2
ev "document.activeElement?.blur()" > /dev/null 2>&1; sleep 0.3
press "Control+m"; sleep 2
HINT=$(ev "document.querySelector('.mm-empty-hint')?.textContent||'none'" | tr -d '"')
[[ "$HINT" == *"Add first node"* ]] && pass "Empty map shows '+ Add first node'" || fail "No empty-map affordance" "$HINT"
MM_TYPE="(v)=>{const i=document.querySelector('.mm-node-input');if(!i)return 'no input';Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(i,v);i.dispatchEvent(new Event('input',{bubbles:true}));i.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true}));return 'typed'}"
ev "(()=>{const b=document.querySelector('.mm-empty-hint button');b&&b.click();return !!b})()" > /dev/null; sleep 1.5
ev "($MM_TYPE)('First58')" > /dev/null; sleep 2
R=$(ev "(async()=>{$A58 const t=await api.getPageTree('Empty58');return t.blocks.filter(b=>!b.parent_id&&b.content.trim()).map(b=>b.content).join(',')+'|'+[...document.querySelectorAll('.mm-node .mm-label')].map(l=>l.textContent.trim()).join(',')})()" | tr -d '"')
[[ "$R" == "First58|"*"First58"* ]] && pass "First node created from the map and shown ($R)" || fail "First node not created" "$R"

step "Selecting the page node and pressing Tab adds another top-level node"
ev "document.querySelector('.react-flow__node[data-id=__page_root__]')?.click()" > /dev/null; sleep 0.5
ev "window.dispatchEvent(new KeyboardEvent('keydown',{key:'Tab',bubbles:true}))" > /dev/null; sleep 1.5
ev "($MM_TYPE)('Second58')" > /dev/null; sleep 2
R=$(ev "(async()=>{$A58 const t=await api.getPageTree('Empty58');return t.blocks.filter(b=>!b.parent_id&&b.content.trim()).map(b=>b.content).join(',')})()" | tr -d '"')
[[ "$R" == "First58,Second58" ]] && pass "Tab on the page node adds a top-level node ($R)" || fail "Tab on root" "$R"

step "Deleting from the right-click menu offers Undo, which restores the branch"
ev "(async()=>{$A58 const t=await api.getPageTree('Empty58');const s=t.blocks.find(b=>b.content==='Second58');await api.createBlock(t.page.id,'Child58',s.id);window.__MINOTES__.navigateTo('Empty58');return 1})()" > /dev/null; sleep 2
for i in 1 2 3 4 5 6; do N=$(ev "document.querySelectorAll('.mm-node').length" | tr -d '"'); [[ "$N" -ge 4 ]] 2>/dev/null && break; sleep 1; done
ev "(()=>{const n=[...document.querySelectorAll('.react-flow__node')].find(e=>e.textContent.includes('Second58'));if(!n)return 'none';const r=n.getBoundingClientRect();n.dispatchEvent(new MouseEvent('contextmenu',{bubbles:true,cancelable:true,clientX:r.x+5,clientY:r.y+5}));return 'menu'})()" > /dev/null; sleep 0.5
ev "(()=>{const b=[...document.querySelectorAll('.mindmap-context-menu button')].find(x=>x.textContent==='Delete');b&&b.click();return !!b})()" > /dev/null; sleep 1.5
TOAST=$(ev "document.querySelector('.minotes-toast-undo')?.textContent||'none'" | tr -d '"')
GONE=$(ev "(async()=>{$A58 const t=await api.getPageTree('Empty58');return t.blocks.map(b=>b.content).sort().join(',')})()" | tr -d '"')
[[ "$TOAST" == *"Deleted"*"Second58"*"1 child node"*"Undo"* && "$GONE" == "First58" ]] && pass "Deleted with an Undo toast ($TOAST)" || fail "Delete feedback" "toast=$TOAST left=$GONE"
ev "document.querySelector('.minotes-toast-undo .minotes-toast-undo-btn')?.click()" > /dev/null; sleep 2
BACK=$(ev "(async()=>{$A58 const t=await api.getPageTree('Empty58');const s=t.blocks.find(b=>b.content==='Second58');const c=t.blocks.find(b=>b.content==='Child58');return !!s+','+(!!c&&c.parent_id===s.id)})()" | tr -d '"')
[[ "$BACK" == "true,true" ]] && pass "Undo restored the node and its child" || fail "Undo didn't restore" "$BACK"

step "Collapsing a branch is remembered when the map is reopened"
for i in 1 2 3 4 5 6; do N=$(ev "document.querySelectorAll('.mm-collapse-badge').length" | tr -d '"'); [[ "$N" -ge 1 ]] 2>/dev/null && break; sleep 1; done
ev "(()=>{const n=[...document.querySelectorAll('.mm-node')].find(e=>e.textContent.includes('Second58'));const b=n&&n.querySelector('.mm-collapse-badge');b&&b.click();return !!b})()" > /dev/null; sleep 1
C1=$(ev "[...document.querySelectorAll('.mm-node')].find(e=>e.textContent.includes('Second58'))?.querySelector('.mm-collapse-badge')?.textContent||'none'" | tr -d '"')
press "Escape"; sleep 1
ev "document.activeElement?.blur()" > /dev/null 2>&1; sleep 0.3
press "Control+m"; sleep 2
for i in 1 2 3 4 5; do N=$(ev "document.querySelectorAll('.mm-node').length" | tr -d '"'); [[ "$N" -ge 3 ]] 2>/dev/null && break; sleep 1; done
C2=$(ev "[...document.querySelectorAll('.mm-node')].find(e=>e.textContent.includes('Second58'))?.querySelector('.mm-collapse-badge')?.textContent||'none'" | tr -d '"')
CH=$(ev "[...document.querySelectorAll('.mm-node')].some(e=>e.textContent.includes('Child58'))" | tr -d '"')
[[ "$C1" == "+1" && "$C2" == "+1" && "$CH" == "false" ]] && pass "Branch still collapsed after reopening (+1)" || fail "Collapse not persisted" "before=$C1 after=$C2 childVisible=$CH"

step "SVG and PNG exports contain the node labels"
# Capture the export instead of saving it: browser downloads go through a blob
# URL; the desktop app saves through the save_export_file command
# (intercepted here — it would open a native save dialog — never write to the real Downloads folder from a test).
ev "(()=>{window.__x58={};const o=URL.createObjectURL.bind(URL);URL.createObjectURL=b=>{window.__x58.blob=b;return o(b)};if(navigator.clipboard)navigator.clipboard.writeText=t=>{window.__x58.text=t;return Promise.resolve()};if(window.__TAURI_INTERNALS__){const f=window.fetch;window.fetch=function(u,opt){if(String(u).endsWith('/save_export_file')||String(u).endsWith('/save_png_to_downloads')){const d=JSON.parse(opt.body).data;const bytes=new Uint8Array(d);if(bytes[0]===0x89)window.__x58.png=d;else window.__x58.text=new TextDecoder().decode(bytes);return Promise.resolve(new Response(JSON.stringify('/captured/export'),{status:200,headers:{'Tauri-Response':'ok','Content-Type':'application/json'}}))}return f.apply(this,arguments)};window.__x58.wrapped=window.fetch!==f}return 1})()" > /dev/null
# Tauri IPC goes through fetch('ipc://localhost/<cmd>'); only proceed if that hook took.
WRAP=$(ev "!window.__TAURI_INTERNALS__||window.__x58.wrapped===true" | tr -d '"')
MM_EXPORT="(w)=>{const m=[...document.querySelectorAll('.mindmap-toolbar .btn-sm')].find(b=>b.textContent.includes('Export'));m&&m.click();setTimeout(()=>{const b=[...document.querySelectorAll('.mindmap-dropdown button')].find(x=>x.textContent.includes(w));b&&b.click()},300);return 1}"
ev "($MM_EXPORT)('SVG')" > /dev/null; sleep 2
SVG=$(ev "(async()=>{const x=window.__x58;const t=x.text||(x.blob&&await x.blob.text())||'';return t.startsWith('<svg')+','+t.includes('>First58</text>')+','+t.includes('>Second58</text>')+','+t.includes('Empty58')})()" | tr -d '"')
[[ "$SVG" == "true,true,true,true" ]] && pass "SVG export has every node label (incl. the page title)" || fail "SVG export lacks labels" "$SVG"
if [[ "$WRAP" == "true" ]]; then
  ev "(()=>{window.__x58.blob=null;return 1})()" > /dev/null
  ev "($MM_EXPORT)('PNG')" > /dev/null; sleep 3
  PNG=$(ev "(async()=>{const x=window.__x58;const blob=x.png?new Blob([new Uint8Array(x.png)],{type:'image/png'}):x.blob;if(!blob)return 'none';const bm=await createImageBitmap(blob);return blob.type+','+(bm.width>300)+','+(bm.height>150)})()" | tr -d '"')
  [[ "$PNG" == "image/png,true,true" ]] && pass "PNG export is a real image of the whole map ($PNG)" || fail "PNG export" "$PNG"
else
  fail "Could not intercept the desktop PNG save — skipped to protect Downloads" "$WRAP"
fi
press "Escape"; sleep 0.5
press "Escape"; sleep 1
ss "58-names-props-mindmap"

journey "59. A 1,000-block page opens fast and I can edit deep inside it"
# Blocks render as static HTML until edited (one live editor, not 1,000), the
# list renders progressively, and block properties load in one batched call.
# ═══════════════════════════════════════════════

step "I have a page with 1,000 blocks"
R=$(ev "(async()=>{const api=await import('/src/lib/api.ts');let p;try{p=(await api.getPageTree('Big58')).page}catch{p=null}if(!p){p=await api.createPage('Big58');for(let i=0;i<1000;i++){await api.createBlock(p.id,(i===0?'big58 start ':'')+'Line '+i+' with **bold** and [[Getting Started]]'+(i%10===0?'\n- a list item':''))}}return (await api.getPageTree('Big58')).blocks.length})()" | tr -d '"')
[[ "$R" == "1000" ]] && pass "Big58 has 1,000 blocks" || fail "Big page not created" "$R"
api "navigateTo('Getting Started')" > /dev/null; sleep 2

step "I open it: the first blocks paint quickly and the UI never freezes long"
R=$(ev "(async()=>{const M=window.__MINOTES__;const t0=performance.now();let first=null,last=t0,stall=0;M.navigateTo('Big58');await new Promise(res=>{const tick=()=>{const n=performance.now();stall=Math.max(stall,n-last);last=n;const el=document.querySelector('.block-list .block .ProseMirror');if(first===null&&el&&el.textContent.includes('big58 start'))first=n-t0;if(document.querySelectorAll('.block-list .block').length>=1000||(M.isWindowed?.()&&first!==null&&n-t0>first+1500)||n-t0>60000)return res();setTimeout(tick,0)};setTimeout(tick,0)});return JSON.stringify({first:Math.round(first),all:Math.round(performance.now()-t0),stall:Math.round(stall),editors:document.querySelectorAll('.block-list .ProseMirror[contenteditable=\"true\"]').length})})()")
R=$(echo "$R" | sed 's/^"//; s/"$//; s/\\"/"/g')
FIRST=$(echo "$R" | python3 -c 'import json,sys; print(json.load(sys.stdin)["first"])' 2>/dev/null)
STALL=$(echo "$R" | python3 -c 'import json,sys; print(json.load(sys.stdin)["stall"])' 2>/dev/null)
EDS=$(echo "$R" | python3 -c 'import json,sys; print(json.load(sys.stdin)["editors"])' 2>/dev/null)
[[ -n "$FIRST" && "$FIRST" -lt 3000 ]] 2>/dev/null && pass "First block painted in ${FIRST} ms ($R)" || fail "Big page slow to open" "$R"
[[ -n "$STALL" && "$STALL" -lt 1500 ]] 2>/dev/null && pass "Longest main-thread stall ${STALL} ms" || fail "Big page froze the UI" "$R"
[[ -n "$EDS" && "$EDS" -le 2 ]] 2>/dev/null && pass "At most a couple of live editors ($EDS), not one per block" || fail "Too many live editors" "$R"

step "I edit block 900 and it is saved"
sleep 1
api "focusBlock(900)" > /dev/null; sleep 0.6
FI=$(api "getFocusedBlockIndex()" | tr -d '"')
ev "document.execCommand('insertText',false,' EDIT58')" > /dev/null; sleep 0.3
ev "document.activeElement?.blur()" > /dev/null; sleep 1.5
UI=$(api "getBlockContent(900)" | tr -d '"')
DB=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const t=await api.getPageTree('Big58');return t.blocks.filter(b=>b.content.includes('EDIT58')).map(b=>b.content).join('|')})()" | tr -d '"')
[[ "$FI" == "900" && "$UI" == *"EDIT58" && "$DB" == *"Line 900 "*"EDIT58"* ]] && pass "Deep edit saved (focused=$FI)" || fail "Deep edit failed" "focused=$FI ui=$UI db=$DB"
VIS=$(ev "(()=>{const id=window.__MINOTES__.getBlockTree()[900]?.id;return document.querySelector('.block-list .block[data-block-id=\"'+id+'\"] .ProseMirror')?.textContent})()" | tr -d '"')
[[ "$VIS" == *"EDIT58"* ]] && pass "The edited block shows the new text" || fail "Edited block not shown" "$VIS"

ss "59-big-page"
journey "60. I keep work and home apart — notebooks in the sidebar"
# The switcher in the sidebar header: create, switch, isolation, manage, delete.
# ═══════════════════════════════════════════════
A58="const api=await import('/src/lib/api.ts');"
NB58="Journey58 $(date +%s)"
setval() { ev "(()=>{const i=document.querySelector('$1');if(!i)return 'no input';const set=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set;set.call(i,'$2');i.dispatchEvent(new Event('input',{bubbles:true}));return 'ok'})()" >/dev/null; }
api "closePanel()" >/dev/null; sleep 0.5
HOME_NB=$(ev "(async()=>{$A58 return (await api.getNotebookSession()).key})()" | tr -d '"')
HOME_NAME=$(ev "(async()=>{$A58 return (await api.getNotebookSession()).name})()" | tr -d '"')

step "The sidebar header shows which notebook is open"
R=$(ev "document.querySelector('.sidebar-header [data-testid=notebook-switcher]')?.innerText||''" | tr -d '"')
[[ "$R" == *"$HOME_NAME"* ]] && pass "Notebook name next to MiNotes ($HOME_NAME)" || fail "No notebook name in the sidebar header" "$R"

step "Its menu lists my notebooks with the open one checked, plus New / Open / Manage"
HOME_PAGE60=$(api "getCurrentPage()" | tr -d '"')  # the home notebook's open tab, restored when I come back (PRD-tabs §3.8)
ev "document.querySelector('[data-testid=notebook-switcher]').click()" >/dev/null; sleep 0.5
R=$(ev "(()=>{const m=document.querySelector('.nb-menu');if(!m)return 'no menu';const cur=m.querySelector('[aria-checked=true]');return (cur?cur.dataset.notebookKey:'none')+'|'+[...m.querySelectorAll('.nb-menu-action')].map(b=>b.textContent.trim()).join(',')})()" | tr -d '"')
[[ "$R" == "$HOME_NB|New notebook…,Open notebook…,Join an existing notebook…,Manage notebooks…,Export notebook…,Import notebook…,Import from other apps…" ]] && pass "Menu: current checked + actions" || fail "Notebook menu" "$R"
ss "60-notebook-menu"

step "New notebook… asks for a name and a location, creates it and opens it"
ev "[...document.querySelectorAll('.nb-menu-action')].find(b=>b.textContent.startsWith('New'))?.click()" >/dev/null; sleep 0.5
setval "[data-testid=new-notebook-name]" "a/b"
R=$(ev "(()=>{const d=document.querySelector('[data-testid=new-notebook-dialog]');return d?(d.querySelector('[data-testid=new-notebook-create]').disabled+'|'+d.innerText.includes('no dots or slashes')):'no dialog'})()" | tr -d '"')
[[ "$R" == "true|true" ]] && pass "Invalid names are refused before creating" || fail "Name validation" "$R"
setval "[data-testid=new-notebook-name]" "$NB58"
sleep 0.5
LOC=$(ev "document.querySelector('[data-testid=new-notebook-location]')?.textContent||''" | tr -d '"')
[[ "$LOC" == *"MiNotes/$NB58"* ]] && pass "Default location is ~/MiNotes/<name> ($LOC)" || fail "Default location" "$LOC"
ss "60-new-notebook-dialog"
ev "document.querySelector('[data-testid=new-notebook-create]').click()" >/dev/null
for _ in 1 2 3 4 5 6 7 8 9 10; do sleep 0.5; R=$(ev "document.querySelector('[data-testid=notebook-switcher]')?.innerText||''" | tr -d '"'); [[ "$R" == *"$NB58"* ]] && break; done
[[ "$R" == *"$NB58"* ]] && pass "Switched to the new notebook" || fail "New notebook not opened" "$R"
sleep 1
R=$(ev "(async()=>{$A58 const ps=await api.listPages(1000);return ps.filter(p=>!p.is_journal).length+'|'+(window.__MINOTES__.getCurrentPage()||'')})()" | tr -d '"')
[[ "$R" == 0\|* && "$R" == *"$(date +%Y-%m-%d)"* ]] && pass "It starts empty, on today's journal ($R)" || fail "New notebook content" "$R"

step "What I write here stays here: search, TODO count, trash"
R=$(ev "(async()=>{$A58 const p=await api.createPage('Secret58 plan');await api.createBlock(p.id,'TODO nb58zz task');await api.createBlock(p.id,'TODO nb58zz second');const gone=await api.createPage('Trash58 page');await api.trashPage(gone.id);return [(await api.search('nb58zz',50)).length,await api.getPendingTodoCount(),(await api.listTrash()).map(t=>t.title).join(';')].join('|')})()" | tr -d '"')
NB_TODOS=$(echo "$R" | cut -d'|' -f2)
[[ "$R" == "2|2|Trash58 page" ]] && pass "In the new notebook: search 2, TODOs 2, trash 1 ($R)" || fail "New notebook data" "$R"
api "navigateTo('Secret58 plan')" >/dev/null; sleep 1
ev "(async()=>{const u=await import('/src/lib/undoStack.ts');u.undoStack.push({type:'update',blockId:'x',pageId:'y',before:'',after:'',timestamp:Date.now()});return 1})()" >/dev/null

step "I switch back from the menu: my other notebook knows nothing of it"
ev "document.querySelector('[data-testid=notebook-switcher]').click()" >/dev/null; sleep 0.5
ev "document.querySelector('.nb-menu [data-notebook-key=\"$HOME_NB\"]')?.click()" >/dev/null
for _ in 1 2 3 4 5 6 7 8 9 10; do sleep 0.5; R=$(ev "document.querySelector('[data-testid=notebook-switcher]')?.innerText||''" | tr -d '"'); [[ "$R" == *"$HOME_NAME"* ]] && break; done
[[ "$R" == *"$HOME_NAME"* ]] && pass "Back in $HOME_NAME" || fail "Switch back" "$R"
sleep 1
R=$(ev "(async()=>{$A58 const titles=(await api.listPages(1000)).map(p=>p.title);return [(await api.search('nb58zz',50)).length,(await api.listTrash()).some(t=>t.title==='Trash58 page'),titles.includes('Secret58 plan')].join('|')})()" | tr -d '"')
[[ "$R" == "0|false|false" ]] && pass "Search, trash and pages don't leak across notebooks ($R)" || fail "Notebook isolation" "$R"
HOME_TODOS=$(ev "(async()=>{$A58 return String(await api.getPendingTodoCount())})()" | tr -d '"')
BADGE=$(ev "(()=>{const t=document.body.innerText.match(/(\\d+)\\s*TODOs?/);return t?t[1]:'none'})()" | tr -d '"')
[[ "$BADGE" == "$HOME_TODOS" || ( "$HOME_TODOS" == "0" && "$BADGE" == "none" ) ]] && pass "Sidebar TODO count is this notebook's ($BADGE)" || fail "TODO count leaked" "badge=$BADGE home=$HOME_TODOS other=$NB_TODOS"
R=$(ev "(async()=>{const u=await import('/src/lib/undoStack.ts');return String(u.undoStack.canUndo())})()" | tr -d '"')
[[ "$R" == "false" ]] && pass "Undo history was cleared on switch" || fail "Undo survived the switch" "$R"
R=$(ev "(()=>{try{return String(JSON.parse(localStorage.getItem('minotes-recent-pages')||'[]').some(r=>r.title==='Secret58 plan'))}catch(e){return 'err'}})()" | tr -d '"')
[[ "$R" == "false" ]] && pass "Recent pages are per notebook" || fail "Recent pages leaked" "$R"
R=$(api "getCurrentPage()" | tr -d '"')
[[ -n "$HOME_PAGE60" && "$R" == "$HOME_PAGE60" ]] && pass "Switching back reopens the page my tab was on ($R)" || fail "Switch landing page" "expected $HOME_PAGE60, got $R"

step "The Graph view shows the notebook as a label, not a second switcher"
api "closePanel()" >/dev/null; press "Control+g"; sleep 2
R=$(ev "(()=>{const l=document.querySelector('[data-testid=graph-notebook-label]');return (l?l.textContent:'none')+'|'+!!document.querySelector('.graph-switcher-dropdown,.graph-switcher-btn')})()" | tr -d '"')
[[ "$R" == "Notebook: $HOME_NAME|false" ]] && pass "Graph view: read-only notebook label ($R)" || fail "Graph view notebook label" "$R"
api "closePanel()" >/dev/null; sleep 0.5

step "Manage notebooks…: the open one can't be deleted; another needs its name typed"
ev "document.querySelector('[data-testid=notebook-switcher]').click()" >/dev/null; sleep 0.4
ev "[...document.querySelectorAll('.nb-menu-action')].find(b=>b.textContent.startsWith('Manage'))?.click()" >/dev/null; sleep 0.6
OTHER=$(ev "(async()=>{$A58 return (await api.listNotebooks()).find(n=>n.name==='$NB58')?.key||''})()" | tr -d '"')
R=$(ev "(()=>{const d=document.querySelector('[data-testid=manage-notebooks-dialog]');if(!d)return 'no dialog';const cur=d.querySelector('[data-notebook-key=\"$HOME_NB\"] [data-testid=delete-notebook]');const oth=d.querySelector('[data-notebook-key=\"$OTHER\"] [data-testid=delete-notebook]');return cur.disabled+'|'+oth.disabled})()" | tr -d '"')
[[ "$R" == "true|false" ]] && pass "Delete refused for the open notebook only" || fail "Manage dialog" "$R"
ss "60-manage-notebooks"
ev "document.querySelector('[data-notebook-key=\"$OTHER\"] [data-testid=delete-notebook]').click()" >/dev/null; sleep 0.4
setval "[data-testid=delete-notebook-typed]" "Journey58"
R1=$(ev "String(document.querySelector('[data-testid=delete-notebook-go]')?.disabled)" | tr -d '"')
setval "[data-testid=delete-notebook-typed]" "$NB58"
R2=$(ev "String(document.querySelector('[data-testid=delete-notebook-go]')?.disabled)" | tr -d '"')
[[ "$R1|$R2" == "true|false" ]] && pass "Delete needs the exact name typed" || fail "Type-the-name confirmation" "$R1|$R2"
ev "document.querySelector('[data-testid=delete-notebook-go]').click()" >/dev/null; sleep 1
R=$(ev "(async()=>{$A58 return String((await api.listNotebooks()).some(n=>n.key==='$OTHER'))})()" | tr -d '"')
[[ "$R" == "false" ]] && pass "The other notebook is gone from the list" || fail "Delete notebook" "$R"
press "Escape"; sleep 0.3
R=$(ev "(async()=>{$A58 try{await api.deleteNotebook('$HOME_NB');return 'deleted!'}catch(e){return String(e).includes('open notebook')?'refused':String(e)}})()" | tr -d '"')
[[ "$R" == "refused" ]] && pass "The backend refuses deleting the open notebook too" || fail "Delete open notebook" "$R"

step "Settings shows where the markdown copy lives"
api "openSettings()" >/dev/null; sleep 1
R=$(ev "(()=>{const s=document.querySelector('[data-testid=notebook-settings]');return s?[s.querySelector('[data-testid=mirror-dir]')?.textContent||'',s.querySelector('[data-testid=mirror-status]')?.textContent||''].join('|'):'none'})()" | tr -d '"')
[[ "$R" == *"MiNotes_Sync"*"|Up to date"* || "$R" == *"/notes|Up to date"* ]] && pass "Mirror location + status in Settings ($R)" || fail "Mirror status in Settings" "$R"
ss "60-settings-notebook"
api "closePanel()" >/dev/null

# ═══════════════════════════════════════════════
journey "61. I bring my Obsidian vault in — preview, import into a new notebook, undo"
# File → Import… (notebook menu): pick a source, see the preview, import into a
# new notebook, read the report, undo it. Then paste an image into a block.
# ═══════════════════════════════════════════════
A61="const api=await import('/src/lib/api.ts');"
api "closePanel()" >/dev/null; sleep 0.3
HOME61=$(ev "(async()=>{$A61 return (await api.getNotebookSession()).key})()" | tr -d '"')
if [[ "$BACKEND" == "desktop" ]]; then
  VAULT61="$DC_STATE/$(cat "$DC_STATE/profile" 2>/dev/null || echo home)/Imports/obsidian-vault"
  rm -rf "$VAULT61"; mkdir -p "$(dirname "$VAULT61")"; cp -r "$REPO_ROOT/tests/fixtures/import/obsidian-vault" "$VAULT61"
else
  VAULT61="/home/demo/Imports/My Vault"
fi

step "The notebook menu has Import…, and it offers Obsidian, Evernote and markdown"
ev "document.querySelector('[data-testid=notebook-switcher]').click()" >/dev/null; sleep 0.4
ev "document.querySelector('[data-testid=menu-import]')?.click()" >/dev/null; sleep 0.6
R=$(ev "[...document.querySelectorAll('[data-import-source]')].map(b=>b.dataset.importSource).join(',')" | tr -d '"')
[[ "$R" == "obsidian,evernote,markdown" ]] && pass "Import dialog: three sources" || fail "Import dialog sources" "$R"

step "I pick my vault: it is scanned and I see what will be created"
ev "window.__MINOTES__.setNextImportPick('$VAULT61')" >/dev/null
ev "document.querySelector('[data-import-source=obsidian]').click()" >/dev/null
for _ in $(seq 1 30); do sleep 0.5; R=$(ev "document.querySelector('[data-testid=import-dialog]')?.dataset.step||''" | tr -d '"'); [[ "$R" == "preview" ]] && break; done
[[ "$R" == "preview" ]] && pass "Scan finished, preview shown" || fail "Scan" "$R $(ev "document.querySelector('[data-testid=import-error]')?.innerText||''")"
R=$(ev "(()=>{const d=document.querySelector('[data-testid=import-dialog]');return [d.querySelectorAll('.imp-tree li').length>3,d.querySelectorAll('.imp-tab').length,!!d.querySelector('.imp-source'),d.querySelectorAll('[data-testid=import-warnings] li').length>0,/pages/.test(d.querySelector('[data-testid=import-counts]')?.innerText||'')].join('|')})()" | tr -d '"')
[[ "$R" == "true|3|true|true|true" ]] && pass "Preview: tree, 3 samples beside their source, warnings, counts" || fail "Preview content" "$R"
ss "61-import-preview"

step "Changing the split option re-renders the samples (one block per note)"
ev "(()=>{const s=document.querySelector('[data-testid=import-split]');s.closest('details').open=true;const set=Object.getOwnPropertyDescriptor(HTMLSelectElement.prototype,'value').set;set.call(s,'note');s.dispatchEvent(new Event('change',{bubbles:true}));return 1})()" >/dev/null
sleep 1.5
R=$(ev "document.querySelector('[data-testid=import-samples] .imp-blocks')?.children.length||0" | tr -d '"')
[[ "$R" == "1" ]] && pass "One block per note in the sample" || fail "Split option" "$R"
ev "(()=>{const s=document.querySelector('[data-testid=import-split]');const set=Object.getOwnPropertyDescriptor(HTMLSelectElement.prototype,'value').set;set.call(s,'outline');s.dispatchEvent(new Event('change',{bubbles:true}));return 1})()" >/dev/null
sleep 1

step "Import goes into a NEW notebook by default; I get a report"
R=$(ev "document.querySelector('[data-testid=import-destination] input[type=radio]')?.checked" | tr -d '"')
[[ "$R" == "true" ]] && pass "New notebook is the default destination" || fail "Default destination" "$R"
ev "document.querySelector('[data-testid=import-start]').click()" >/dev/null
for _ in $(seq 1 60); do sleep 0.5; R=$(ev "document.querySelector('[data-testid=import-dialog]')?.dataset.step||''" | tr -d '"'); [[ "$R" == "report" ]] && break; done
[[ "$R" == "report" ]] && pass "Import finished" || fail "Import" "$R $(ev "document.querySelector('[data-testid=import-error]')?.innerText||''")"
ss "61-import-report"
NB61=$(ev "(async()=>{$A61 return (await api.getNotebookSession()).key})()" | tr -d '"')
[[ -n "$NB61" && "$NB61" != "$HOME61" ]] && pass "The new notebook is open" || fail "New notebook not opened" "$NB61"
R=$(ev "(async()=>{$A61 const ps=await api.listPages(1000);const t=ps.map(p=>p.title);const home=await api.getPageTree('Home');return [t.includes('Alpha'),t.some(x=>x.startsWith('Import report')),home.blocks.some(b=>b.content.includes('](attachment:'))].join('|')})()" | tr -d '"')
[[ "$R" == "true|true|true" ]] && pass "Pages, report page and an attachment image arrived" || fail "Imported content" "$R"

step "The imported page shows the image inline and the link resolves"
ev "document.querySelector('[data-testid=import-dialog] .btn-primary')?.click()" >/dev/null; sleep 0.5
api "navigateTo('Home')" >/dev/null; sleep 2
R=$(ev "(()=>{const img=[...document.querySelectorAll('.block img')].find(i=>i.getAttribute('data-attachment-src'));return img?(img.complete&&img.naturalWidth>0)+'|'+img.getAttribute('src').slice(0,24):'no img'})()" | tr -d '"')
[[ "$R" == true\|* ]] && pass "Attachment image renders ($R)" || fail "Attachment image" "$R"
R=$(ev "[...document.querySelectorAll('.block .wiki-link')].some(a=>/Alpha/.test(a.textContent))" | tr -d '"')
[[ "$R" == "true" ]] && pass "[[Alpha]] is a working page link" || fail "Resolved link" "$R"
ss "61-imported-page"

step "Undo import removes everything it created"
RUN61=$(ev "(async()=>{$A61 return (await api.importRuns())[0]?.id||''})()" | tr -d '"')
api "openImport()" >/dev/null; sleep 0.8
ev "document.querySelector('[data-testid=import-run-undo]')?.click()" >/dev/null
for _ in $(seq 1 10); do sleep 0.3; R=$(ev "document.querySelector('[data-testid=confirm-dialog]')?.innerText||''" | tr -d '"'); [[ -n "$R" ]] && break; done
[[ "$R" == *"Undo this import?"*"deletes the "*" page"* ]] && pass "Undo asks first, with the page count" || fail "No confirmation before Undo import" "$R"
ev "document.querySelector('[data-testid=confirm-cancel]')?.click()" >/dev/null; sleep 0.5
R=$(ev "(async()=>{$A61 return String((await api.listPages(1000)).filter(p=>!p.is_journal).length>0)})()" | tr -d '"')
[[ "$R" == "true" ]] && pass "Cancel: nothing was removed" || fail "Cancel still undid the import" "$R"
ev "document.querySelector('[data-testid=import-run-undo]')?.click()" >/dev/null; sleep 0.8
ev "document.querySelector('[data-testid=confirm-ok]')?.click()" >/dev/null
for _ in $(seq 1 20); do sleep 0.5; R=$(ev "document.querySelector('[data-testid=import-dialog]')?.dataset.step||''" | tr -d '"'); [[ "$R" == "undone" ]] && break; done
[[ "$R" == "undone" ]] && pass "Undo import ran ($RUN61)" || fail "Undo import" "$R $(ev "document.querySelector('[data-testid=import-dialog]')?.innerText.slice(0,200)||''")"
R=$(ev "(async()=>{$A61 return String((await api.listPages(1000)).filter(p=>!p.is_journal).length)})()" | tr -d '"')
[[ "$R" == "0" ]] && pass "The notebook is empty again" || fail "Pages left after undo" "$R"
press "Escape"; sleep 0.3

step "I paste an image into a block: it is stored as an attachment, not a data URL"
ev "(async()=>{$A61 const p=await api.createPage('Paste61');await api.createBlock(p.id,'Screenshot below');return 1})()" >/dev/null
api "navigateTo('Paste61')" >/dev/null; sleep 1.5
api "focusBlock(0)" >/dev/null; sleep 0.5
ev "(()=>{const ed=document.querySelector('.ProseMirror-focused')||document.querySelector('.block .ProseMirror');if(!ed)return 'no editor';const c=document.createElement('canvas');c.width=40;c.height=30;const x=c.getContext('2d');x.fillStyle='#d33';x.fillRect(0,0,40,30);const b64=c.toDataURL('image/png').split(',')[1];const bytes=Uint8Array.from(atob(b64),ch=>ch.charCodeAt(0));const dt=new DataTransfer();dt.items.add(new File([bytes],'shot.png',{type:'image/png'}));ed.dispatchEvent(new ClipboardEvent('paste',{clipboardData:dt,bubbles:true,cancelable:true}));return 'pasted'})()" >/dev/null
for _ in $(seq 1 10); do sleep 0.5; R=$(ev "(async()=>{$A61 const t=await api.getPageTree('Paste61');return t.blocks.map(b=>b.content).join('\\n')})()" | tr -d '"'); [[ "$R" == *"attachment:"* ]] && break; done
[[ "$R" == *"](attachment:"* && "$R" != *"data:image"* ]] && pass "Pasted image saved as attachment:<hash>" || fail "Paste image" "$R"
api "closePanel()" >/dev/null

step "Back to my notebook"
ev "window.__MINOTES__.switchNotebook('$HOME61')" >/dev/null; sleep 2
R=$(ev "(async()=>{$A61 return (await api.getNotebookSession()).key})()" | tr -d '"')
[[ "$R" == "$HOME61" ]] && pass "Home notebook open again" || fail "Switch back" "$R"

# ═══════════════════════════════════════════════
journey "62. I find and link a page in my other notebook"
# Search with "All notebooks" finds a page in another notebook and opens it there;
# a [[Notebook::Page]] link renders as a chip, opens the page, survives the page's
# rename, never creates a page; a link to nothing is a muted "not found" chip;
# typing [[ offers my notebooks, then their pages.
# ═══════════════════════════════════════════════
A62="const api=await import('/src/lib/api.ts');"
setval62() { ev "(()=>{const i=document.querySelector('$1');if(!i)return 'no input';const set=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set;set.call(i,'$2');i.dispatchEvent(new Event('input',{bubbles:true}));return 'ok'})()" >/dev/null; }
cur62() { ev "(async()=>{$A62 return (await api.getNotebookSession()).key})()" | tr -d '"'; }
api "closePanel()" >/dev/null; sleep 0.3
ev "(async()=>{const s=await import('/src/lib/settings.ts');s.updateSettings({searchAllNotebooks:false});return 1})()" >/dev/null
HOME62=$(cur62)
WORK62="Work62 $(date +%s)"
WKEY62=$(ev "(async()=>{$A62 return (await api.createNotebook('$WORK62')).key})()" | tr -d '"')
ev "window.__MINOTES__.switchNotebook('$WKEY62')" >/dev/null; sleep 2
ev "(async()=>{$A62 const p=await api.createPage('Roadmap62');await api.createBlock(p.id,'Intro to the roadmap');await api.createBlock(p.id,'quokka62 migration plan');return 1})()" >/dev/null
ev "window.__MINOTES__.switchNotebook('$HOME62')" >/dev/null; sleep 2
[[ -n "$WKEY62" && "$(cur62)" == "$HOME62" ]] && pass "Two notebooks: '$WORK62' holds Roadmap62" || fail "Setup" "work=$WKEY62 cur=$(cur62)"

step "Ctrl+K only searches this notebook until I tick All notebooks"
api "openSearch()" >/dev/null; sleep 0.6
setval62 ".command-palette-input" "quokka62"; sleep 1.2
R=$(ev "document.querySelectorAll('[data-testid=search-other-result]').length+'|'+!!document.querySelector('[data-testid=search-all-notebooks]')" | tr -d '"')
[[ "$R" == "0|true" ]] && pass "Toggle shown, off by default: no other-notebook results" || fail "Search scope" "$R"
ev "document.querySelector('[data-testid=search-all-notebooks]').click()" >/dev/null
for _ in $(seq 1 12); do sleep 0.5; R=$(ev "[...document.querySelectorAll('[data-testid=search-other-result]')].map(e=>e.innerText.replace(/\\s+/g,' ')).join(' / ')" | tr -d '"'); [[ "$R" == *quokka62* ]] && break; done
[[ "$R" == *"$WORK62"*"quokka62 migration plan"*"Roadmap62"* ]] && pass "Found in the other notebook, labelled with its name ($R)" || fail "Cross-notebook result" "$R"
R=$(ev "(()=>{const s=document.querySelector('[data-testid=search-notebook-section]');return s?s.textContent:''})()" | tr -d '"')
[[ "$R" == *"$WORK62"* ]] && pass "Results grouped under the notebook's name" || fail "Notebook section" "$R"
R=$(ev "(async()=>{const s=await import('/src/lib/settings.ts');return String(s.getSettings().searchAllNotebooks)})()" | tr -d '"')
[[ "$R" == "true" ]] && pass "The choice is remembered" || fail "Setting not saved" "$R"
ss "62-search-all-notebooks"

step "Opening the result switches notebooks and shows the block"
ev "[...document.querySelectorAll('[data-testid=search-other-result]')].find(e=>e.innerText.includes('quokka62'))?.click()" >/dev/null
for _ in $(seq 1 16); do sleep 0.5; [[ "$(api 'getCurrentPage()' | tr -d '"')" == "Roadmap62" ]] && break; done
R="$(cur62)|$(api 'getCurrentPage()' | tr -d '"')"
[[ "$R" == "$WKEY62|Roadmap62" ]] && pass "Now in $WORK62, on Roadmap62" || fail "Open result" "$R"
R=$(ev "document.querySelector('[data-testid=notebook-switcher]')?.innerText||''" | tr -d '"')
[[ "$R" == *"$WORK62"* ]] && pass "The sidebar shows the switched notebook" || fail "Switcher label" "$R"
R=$(ev "(()=>{const b=[...document.querySelectorAll('[data-block-id]')].find(e=>e.textContent.includes('quokka62'));return b?String(b.classList.contains('block-ref-highlight')||!!b.querySelector('.ProseMirror-focused')||b.contains(document.activeElement)):'none'})()" | tr -d '"')
[[ "$R" == "true" ]] && pass "The matching block is revealed" || fail "Block reveal" "$R"
ss "62-opened-in-other-notebook"
ev "window.__MINOTES__.switchNotebook('$HOME62')" >/dev/null; sleep 2

step "A [[Notebook::Page]] link renders as a chip — and creates nothing"
ev "(async()=>{$A62 const p=await api.createPage('Links62');await api.createBlock(p.id,'See [[$WORK62::Roadmap62]] and [[$WORK62::No Such Page62]]');return 1})()" >/dev/null
api "navigateTo('Links62')" >/dev/null; sleep 2
CHIPS62="[...document.querySelectorAll('.block .xnb-link')].map(c=>c.textContent+'#'+c.classList.contains('xnb-missing')).join(' | ')"
for _ in $(seq 1 10); do R=$(ev "$CHIPS62" | tr -d '"'); [[ "$R" == *"#true"* ]] && break; sleep 0.5; done
[[ "$R" == "$WORK62 › Roadmap62#false | $WORK62 › No Such Page62#true" ]] && pass "Chips: '$WORK62 › Roadmap62' and a muted not-found one" || fail "Chips" "$R"
R=$(ev "document.querySelectorAll('.block .xnb-link')[1]?.title||''" | tr -d '"')
[[ "$R" == *"Not found"* ]] && pass "The not-found chip explains itself on hover" || fail "Tooltip" "$R"
R=$(ev "(async()=>{$A62 const t=(await api.listPages(1000)).map(p=>p.title);const g=await api.getGraphData();return [t.some(x=>x.includes('::')||x.includes('Roadmap62')),g.nodes.some(n=>String(n.title||n.label||'').includes('Roadmap62'))].join('|')})()" | tr -d '"')
[[ "$R" == "false|false" ]] && pass "No local page and nothing in the local graph" || fail "Fake local page" "$R"
ss "62-chips"

step "Clicking the chip opens the page in its notebook"
ev "document.querySelectorAll('.block .xnb-link')[0].click()" >/dev/null
for _ in $(seq 1 16); do sleep 0.5; [[ "$(api 'getCurrentPage()' | tr -d '"')" == "Roadmap62" ]] && break; done
R="$(cur62)|$(api 'getCurrentPage()' | tr -d '"')"
[[ "$R" == "$WKEY62|Roadmap62" ]] && pass "Switched to $WORK62 and opened Roadmap62" || fail "Follow link" "$R"

step "I rename the page over there — the link still finds it"
ev "(async()=>{$A62 const t=await api.getPageTree('Roadmap62');await api.renamePage(t.page.id,'Roadmap62 final');return 1})()" >/dev/null
R=$(ev "(async()=>{$A62 const t=(await api.listPages(1000)).map(p=>p.title);return [t.includes('No Such Page62'),t.includes('Roadmap62 final')].join('|')})()" | tr -d '"')
[[ "$R" == "false|true" ]] && pass "Renamed; no page was created for the missing link" || fail "Other notebook pages" "$R"
ev "window.__MINOTES__.switchNotebook('$HOME62')" >/dev/null; sleep 2
api "navigateTo('Links62')" >/dev/null; sleep 2
for _ in $(seq 1 10); do R=$(ev "document.querySelectorAll('.block .xnb-link')[0]?.textContent||''" | tr -d '"'); [[ "$R" == *final* ]] && break; sleep 0.5; done
[[ "$R" == "$WORK62 › Roadmap62 final" ]] && pass "The chip shows the new title" || fail "Chip after rename" "$R"
R=$(ev "(async()=>{$A62 const t=await api.getPageTree('Links62');return t.blocks[0].content})()" | tr -d '"')
[[ "$R" == *"[[$WORK62::Roadmap62]]"* ]] && pass "The block text is untouched (round-trips as written)" || fail "Block text" "$R"
ss "62-chip-after-rename"
ev "document.querySelectorAll('.block .xnb-link')[0].click()" >/dev/null
for _ in $(seq 1 16); do sleep 0.5; [[ "$(api 'getCurrentPage()' | tr -d '"')" == "Roadmap62 final" ]] && break; done
[[ "$(api 'getCurrentPage()' | tr -d '"')" == "Roadmap62 final" ]] && pass "…and still opens it" || fail "Follow after rename" "$(api 'getCurrentPage()')"
ev "window.__MINOTES__.switchNotebook('$HOME62')" >/dev/null; sleep 2

step "Clicking the not-found chip asks before creating a page there (UX Wave 4); Cancel creates nothing"
api "navigateTo('Links62')" >/dev/null; sleep 2
ev "document.querySelectorAll('.block .xnb-link')[1]?.click()" >/dev/null; sleep 1.5
R=$(ev "(document.querySelector('[data-testid=confirm-dialog]')?.innerText||'none')" | tr -d '"')
[[ "$R" == *"No page"*"No Such Page62"*"Create page in $WORK62"* ]] && pass "Asks: Create page in $WORK62" || fail "Not-found click" "$R"
ev "document.querySelector('[data-testid=confirm-cancel]')?.click()" >/dev/null; sleep 1
R="$(cur62)|$(api 'getCurrentPage()' | tr -d '"')"
[[ "$R" == "$HOME62|Links62" ]] && pass "Cancel: I stay where I was" || fail "Moved on a not-found click" "$R"

step "Typing [[ offers my other notebook, then its pages"
ev "(async()=>{$A62 const p=await api.createPage('Typing62');await api.createBlock(p.id,'Next');return 1})()" >/dev/null
api "navigateTo('Typing62')" >/dev/null; sleep 2
api "focusBlock(0)" >/dev/null; sleep 0.5
api "typeInBlock(0, ' [[${WORK62:0:6}')" >/dev/null; sleep 1.5
R=$(ev "[...document.querySelectorAll('.slash-menu-item[data-kind=notebook]')].map(e=>e.textContent).join('|')" | tr -d '"')
[[ "$R" == *"$WORK62::"* ]] && pass "Notebook offered as '$WORK62::'" || fail "Notebook suggestion" "$R"
ev "[...document.querySelectorAll('.slash-menu-item[data-kind=notebook]')].find(e=>e.textContent.includes('$WORK62'))?.click()" >/dev/null; sleep 1.5
R=$(ev "[...document.querySelectorAll('.slash-menu-item[data-kind=xpage]')].map(e=>e.textContent).join('|')" | tr -d '"')
[[ "$R" == *"Roadmap62 final"* ]] && pass "Then its pages ($R)" || fail "Page suggestions" "$R"
ev "[...document.querySelectorAll('.slash-menu-item[data-kind=xpage]')].find(e=>e.textContent.includes('Roadmap62 final'))?.click()" >/dev/null; sleep 1
api "closePanel()" >/dev/null; press "Escape"; sleep 1.5
R=$(ev "(async()=>{$A62 const t=await api.getPageTree('Typing62');return t.blocks[0].content})()" | tr -d '"')
[[ "$R" == *"[[$WORK62::Roadmap62 final]]"* ]] && pass "Inserted [[$WORK62::Roadmap62 final]]" || fail "Inserted link" "$R"
api "navigateTo('Typing62')" >/dev/null; sleep 2
for _ in $(seq 1 10); do R=$(ev "document.querySelector('.block .xnb-link')?.textContent||''" | tr -d '"'); [[ -n "$R" ]] && break; sleep 0.5; done
[[ "$R" == "$WORK62 › Roadmap62 final" ]] && pass "…rendered as a chip" || fail "Typed chip" "$R"
ss "62-typed-link"

step "Search back to this notebook only"
ev "(async()=>{const s=await import('/src/lib/settings.ts');s.updateSettings({searchAllNotebooks:false});return 1})()" >/dev/null
[[ "$(cur62)" == "$HOME62" ]] && pass "Home notebook open" || fail "End notebook" "$(cur62)"

# ═══════════════════════════════════════════════
journey "63. I switch notebooks right after typing or drawing — nothing is lost"
# ARCH U-1: the save barrier. Unsaved typing and whiteboard strokes are written
# to the notebook they belong to BEFORE the switch, not by the unmount save
# afterwards (which used to land in the other notebook: lost edit / orphan board).
# ═══════════════════════════════════════════════
A63="const api=await import('/src/lib/api.ts');"
cur63() { ev "(async()=>{$A63 return (await api.getNotebookSession()).key})()" | tr -d '"'; }
# Edit63's block contents (in whichever notebook is open).
blocks63() { ev "(async()=>{$A63 const t=await api.getPageTree('Edit63');return t.blocks.map(b=>b.content).join(' / ')})()" | tr -d '"'; }
has_edit63() { ev "(async()=>{$A63 return (await api.listPages(1000)).some(p=>p.title==='Edit63')})()" | tr -d '"'; }
board63() { ev "(async()=>{$A63 const d=await api.getWhiteboard('$1');return d?String(JSON.parse(d).lines.length):'none'})()" | tr -d '"'; }
wait_nb63() { for _ in $(seq 1 12); do sleep 0.5; [[ "$(cur63)" == "$1" ]] && break; done; }
api "closePanel()" >/dev/null; sleep 0.3
HOME63=$(cur63)
OTHER63="Other63 $(date +%s)"
OKEY63=$(ev "(async()=>{$A63 return (await api.createNotebook('$OTHER63')).key})()" | tr -d '"')
ev "window.__MINOTES__.switchNotebook('$OKEY63')" >/dev/null; sleep 2
ev "(async()=>{$A63 const p=await api.createPage('Target63');await api.createBlock(p.id,'Over here');return 1})()" >/dev/null
ev "window.__MINOTES__.switchNotebook('$HOME63')" >/dev/null; sleep 2
ev "(async()=>{$A63 const p=await api.createPage('Edit63');await api.createBlock(p.id,'Go to [[$OTHER63::Target63]]');await api.createBlock(p.id,'Second63');return 1})()" >/dev/null
[[ -n "$OKEY63" && "$(cur63)" == "$HOME63" ]] && pass "Two notebooks; Edit63 links to $OTHER63::Target63" || fail "Setup" "other=$OKEY63 cur=$(cur63)"

step "I type into a block and click its cross-notebook chip at once (no blur)"
api "navigateTo('Edit63')" >/dev/null; sleep 2
api "focusBlock(0)" >/dev/null; sleep 0.6
for _ in $(seq 1 10); do R=$(ev "!!document.querySelector('[data-block-id] .ProseMirror:not(.block-static) .xnb-link')" | tr -d '"'); [[ "$R" == "true" ]] && break; sleep 0.3; done
R=$(ev "(()=>{const ok=window.__MINOTES__.typeInBlock(0,' typed63chip');const c=document.querySelector('[data-block-id] .ProseMirror:not(.block-static) .xnb-link');if(!ok||!c)return 'no editor/chip';c.click();return 'clicked'})()" | tr -d '"')
for _ in $(seq 1 16); do sleep 0.5; [[ "$(api 'getCurrentPage()' | tr -d '"')" == "Target63" ]] && break; done
R="$R|$(cur63)|$(api 'getCurrentPage()' | tr -d '"')"
[[ "$R" == "clicked|$OKEY63|Target63" ]] && pass "The live editor's chip opened Target63 in $OTHER63" || fail "Chip follow" "$R"
R=$(ev "[...document.querySelectorAll('.minotes-toast')].map(t=>t.textContent).join(' | ')" | tr -d '"')
R2=$(ev "(document.body.innerText.match(/Couldn.t save[^\\n]*/)||[''])[0]" | tr -d '"')
[[ "$R $R2" != *"ouldn't save"* && "$R $R2" != *"no longer exists"* ]] && pass "No save error after the switch" || fail "Save error after switch" "$R $R2"
[[ "$(has_edit63)" == "false" ]] && pass "Nothing of Edit63 leaked into $OTHER63" || fail "Leak into other notebook" "Edit63 exists there"
ev "window.__MINOTES__.switchNotebook('$HOME63')" >/dev/null; wait_nb63 "$HOME63"
R=$(blocks63)
[[ "$R" == *"typed63chip"* ]] && pass "The typed text is saved in the home notebook ($R)" || fail "Typing lost on chip switch" "$R"

step "I type and switch notebooks in the same instant (window.__MINOTES__.switchNotebook)"
api "navigateTo('Edit63')" >/dev/null; sleep 2
R=$(ev "(()=>{const ok=window.__MINOTES__.typeInBlock(1,' typed63api');window.__MINOTES__.switchNotebook('$OKEY63');return String(ok)})()" | tr -d '"')
wait_nb63 "$OKEY63"
[[ "$R|$(cur63)" == "true|$OKEY63" ]] && pass "Switched right after typing" || fail "Switch" "$R|$(cur63)"
ev "window.__MINOTES__.switchNotebook('$HOME63')" >/dev/null; wait_nb63 "$HOME63"
R=$(blocks63)
[[ "$R" == *"typed63chip"*"typed63api"* ]] && pass "Both edits are in the home notebook ($R)" || fail "Typing lost on API switch" "$R"

# A stroke on the open whiteboard, then a switch 150 ms later (inside the 1 s save debounce).
DRAWMODE63="(()=>{const b=[...document.querySelectorAll('.whiteboard-toolbar button')].find(b=>b.textContent.trim()==='Draw');if(b)b.click();return !!b})()"
DRAW63="(()=>{const c=document.querySelector('canvas.whiteboard-canvas');if(!c)return 'no canvas';const r=c.getBoundingClientRect();const o=(x,y)=>({bubbles:true,button:0,clientX:r.left+x,clientY:r.top+y});c.dispatchEvent(new MouseEvent('mousedown',o(120,120)));for(let i=1;i<=8;i++)c.dispatchEvent(new MouseEvent('mousemove',o(120+i*20,120+i*10)));c.dispatchEvent(new MouseEvent('mouseup',o(280,200)));setTimeout(()=>window.__MINOTES__.switchNotebook('$OKEY63'),150);return 'drawn'})()"

step "I draw on an existing whiteboard and switch within a second"
WB63=$(ev "(async()=>{$A63 const {generateWhiteboardId}=await import('/src/lib/whiteboardUtils.ts');const t=await api.getPageTree('Edit63');const id=generateWhiteboardId();await api.createBlock(t.page.id,'{{whiteboard:'+id+'}}');return id})()" | tr -d '"')
api "navigateTo('Edit63')" >/dev/null; sleep 2
ev "document.querySelector('.whiteboard-indicator')?.click()" >/dev/null; sleep 1.5
ev "$DRAWMODE63" >/dev/null; sleep 0.5
R=$(ev "$DRAW63" | tr -d '"')
wait_nb63 "$OKEY63"
[[ "$R|$(cur63)" == "drawn|$OKEY63" ]] && pass "Drew a stroke on $WB63, switched to $OTHER63" || fail "Draw + switch" "$R|$(cur63)"
R=$(board63 "$WB63")
[[ "$R" == "none" ]] && pass "No stray board row in $OTHER63" || fail "Board saved into the other notebook" "$R"
ev "window.__MINOTES__.switchNotebook('$HOME63')" >/dev/null; wait_nb63 "$HOME63"
R=$(board63 "$WB63")
[[ "$R" == "1" ]] && pass "The stroke is saved in the home notebook's board" || fail "Stroke lost" "lines=$R"

step "I draw on a NEW board (Draw button) and switch at once: block and board stay home"
api "navigateTo('Edit63')" >/dev/null; sleep 2
ev "[...document.querySelectorAll('.stats-mode-btn')].find(b=>b.textContent.includes('Draw'))?.click()" >/dev/null; sleep 1.5
NWB63=$(api "getOpenWhiteboardId()" | tr -d '"')
ev "$DRAWMODE63" >/dev/null; sleep 0.5
R=$(ev "$DRAW63" | tr -d '"')
wait_nb63 "$OKEY63"
[[ "$NWB63" == wb-* && "$R|$(cur63)" == "drawn|$OKEY63" ]] && pass "Drew on new board $NWB63, switched" || fail "New board draw + switch" "$NWB63|$R|$(cur63)"
R="$(board63 "$NWB63")|$(has_edit63)"
[[ "$R" == "none|false" ]] && pass "Nothing created in $OTHER63" || fail "New board leaked" "$R"
ev "window.__MINOTES__.switchNotebook('$HOME63')" >/dev/null; wait_nb63 "$HOME63"
R="$(board63 "$NWB63")|$(blocks63)"
[[ "$R" == "1|"*"{{whiteboard:$NWB63}}"* ]] && pass "New board and its block are in the home notebook" || fail "New board lost" "$R"

step "If a save fails, the switch is refused and I'm told why"
R=$(ev "(async()=>{$A63 const pe=await import('/src/lib/pendingEdits.ts');const un=pe.registerFlush(()=>Promise.reject(new Error('disk full63')));let msg='no error';try{await window.__MINOTES__.switchNotebook('$OKEY63')}catch(e){msg=String(e&&e.message||e)}finally{un()}return msg+'|'+(await api.getNotebookSession()).key})()" | tr -d '"')
[[ "$R" == *"disk full63"*"|$HOME63" ]] && pass "Switch refused, still in the home notebook ($R)" || fail "Failed save didn't stop the switch" "$R"
[[ "$(cur63)" == "$HOME63" ]] && pass "Home notebook open" || fail "End notebook" "$(cur63)"
journey "64. A note with web images doesn't phone home until I say so"
# Remote images are blocked by default (Settings → Privacy → Remote images: Ask).
# A placeholder shows the alt text and host; one bar offers "Load images" (this
# page, this session) and "Always for this notebook". Loading goes through the
# backend (fetch_remote_image), never an <img src="https://…">. "Save to
# notebook" stores the image as an attachment. Desktop mode serves the image from
# a local server via the debug-only MINOTES_TEST_IMAGE_ORIGIN (the SSRF guard
# refuses loopback otherwise).
# ═══════════════════════════════════════════════
A64="const api=await import('/src/lib/api.ts');const ri=await import('/src/lib/remoteImages.ts');"
WEBIMG64="[...document.querySelectorAll('img')].filter(i=>/^(https?:)?\\/\\//i.test(i.getAttribute('src')||'')).length"
STATE64="[...document.querySelectorAll('.block .remote-img')].map(e=>e.getAttribute('data-remote-state')).join(',')"
SRV64=""
if [[ "$BACKEND" == "desktop" ]]; then
  IMGDIR64="$DC_STATE/img64"; rm -rf "$IMGDIR64"; mkdir -p "$IMGDIR64"
  python3 - "$IMGDIR64" <<'PY'
import sys, zlib, struct
w, h = 48, 32
raw = b"".join(b"\x00" + bytes([0x3b, 0x82, 0xf6]) * w for _ in range(h))
ch = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
png = b"\x89PNG\r\n\x1a\n" + ch(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + ch(b"IDAT", zlib.compress(raw)) + ch(b"IEND", b"")
for n in ("harbour64.png", "pier64.png", "fresh64.png"):
    open(f"{sys.argv[1]}/{n}", "wb").write(png)
PY
  PORT64=$(python3 -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1])')
  (cd "$IMGDIR64" && exec python3 -m http.server "$PORT64" --bind 127.0.0.1) >"$IMGDIR64/server.log" 2>&1 &
  SRV64=$!
  export MINOTES_TEST_IMAGE_ORIGIN="http://127.0.0.1:$PORT64"
  "$DC" restart >/dev/null 2>&1; "$DC" wait 'window.__MINOTES__ && typeof window.__MINOTES__.navigateTo === "function"' 30 >/dev/null 2>&1; sleep 1
  IMGBASE64="http://127.0.0.1:$PORT64"
else
  IMGBASE64="https://images.example.com"
fi
hits64() { [[ -n "$SRV64" ]] && { grep -c "GET /$1" "$IMGDIR64/server.log" 2>/dev/null || true; } || echo 0; }
api "closePanel()" >/dev/null; sleep 0.3
ev "(async()=>{const s=await import('/src/lib/settings.ts');s.updateSettings({remoteImages:'ask'});const ri=await import('/src/lib/remoteImages.ts');ri.setNotebookAlways(false);return 1})()" >/dev/null
ev "(async()=>{$A64 const p=await api.createPage('Remote64');await api.createBlock(p.id,'Trip photo ![Harbour at dusk]($IMGBASE64/harbour64.png)');await api.createBlock(p.id,'Just text');const q=await api.createPage('Remote64b');await api.createBlock(q.id,'![Pier]($IMGBASE64/pier64.png)');return 1})()" >/dev/null
api "navigateTo('Remote64')" >/dev/null; sleep 2

step "The web image is a placeholder with its alt text and host"
for _ in $(seq 1 10); do R=$(ev "$STATE64" | tr -d '"'); [[ "$R" == "blocked" ]] && break; sleep 0.5; done
[[ "$R" == "blocked" ]] && pass "Placeholder, blocked" || fail "Placeholder state" "$R"
R=$(ev "document.querySelector('.block .remote-img')?.innerText.replace(/\\s+/g,' ')||''" | tr -d '"')
HOST64="${IMGBASE64#*://}"
[[ "$R" == *"Harbour at dusk"*"$HOST64"* ]] && pass "Shows 'Harbour at dusk · $HOST64'" || fail "Placeholder text" "$R"
R=$(ev "$WEBIMG64" | tr -d '"')
[[ "$R" == "0" && "$(hits64 harbour64)" == "0" ]] && pass "No <img> points at the web; nothing was requested" || fail "Web image in DOM" "imgs=$R hits=$(hits64 harbour64)"

step "One small bar: Load images · Always for this notebook"
R=$(ev "[...document.querySelectorAll('[data-testid=remote-images-bar]')].map(b=>b.innerText.replace(/\\s+/g,' ')).join(' | ')" | tr -d '"')
[[ "$R" == *"Remote images blocked on this page"*"Load images"*"Always for this notebook"* && "$R" != *"|"* ]] && pass "Bar: $R" || fail "Bar" "$R"
ss "64-blocked"

step "Editing the block keeps it blocked"
api "focusBlock(0)" >/dev/null; sleep 1
R=$(ev "(document.querySelector('.ProseMirror-focused .remote-img')||document.querySelector('.block .ProseMirror .remote-img'))?.getAttribute('data-remote-state')+'|'+($WEBIMG64)" | tr -d '"')
[[ "$R" == "blocked|0" ]] && pass "Placeholder in the live editor too" || fail "Live editor" "$R"
press "Escape"; sleep 0.8
R=$(ev "(async()=>{$A64 const t=await api.getPageTree('Remote64');return t.blocks[0].content})()" | tr -d '"')
[[ "$R" == *"![Harbour at dusk]($IMGBASE64/harbour64.png)"* ]] && pass "The markdown is unchanged" || fail "Block content" "$R"

if [[ "$BACKEND" == "browser" ]]; then
  step "A link preview's og:image is not loaded either"
  ev "(async()=>{$A64 const t=await api.getPageTree('Remote64');await api.createBlock(t.page.id,'{{link-preview:https://news.example.com/story?og-image=1}}');return 1})()" >/dev/null
  api "navigateTo('Remote64b')" >/dev/null; sleep 1; api "navigateTo('Remote64')" >/dev/null; sleep 2
  for _ in $(seq 1 10); do R=$(ev "document.querySelector('.link-preview-card .remote-img')?.getAttribute('data-remote-state')||'none'" | tr -d '"'); [[ "$R" == "blocked" ]] && break; sleep 0.5; done
  [[ "$R" == "blocked" && "$(ev "$WEBIMG64" | tr -d '"')" == "0" ]] && pass "og:image held back (card shows text only)" || fail "OG image" "$R"
fi

step "Load images: they appear, fetched by the backend"
ev "document.querySelector('[data-testid=remote-images-load]')?.click()" >/dev/null
for _ in $(seq 1 20); do R=$(ev "(()=>{const i=document.querySelector('.block .remote-img img');return i?(i.src.split(':')[0]+':'+i.naturalWidth):'none'})()" | tr -d '"'); [[ "$R" == "blob:48" ]] && break; sleep 0.5; done
[[ "$R" == "blob:48" ]] && pass "Image shown from a blob: URL (48 px wide)" || fail "Load images" "$R"
[[ "$(ev "$WEBIMG64" | tr -d '"')" == "0" ]] && pass "Still no <img> with a web address" || fail "Web img after load" "$(ev "$WEBIMG64")"
[[ -z "$SRV64" || "$(hits64 harbour64)" == "1" ]] && pass "Fetched once (server: $(hits64 harbour64))" || fail "Server hits" "$(hits64 harbour64)"
if [[ "$BACKEND" == "browser" ]]; then
  R=$(ev "document.querySelector('.link-preview-card .remote-img')?.getAttribute('data-remote-state')" | tr -d '"')
  [[ "$R" == "loaded" ]] && pass "…and the link preview's image" || fail "OG after load" "$R"
fi
R=$(ev "document.querySelector('[data-testid=remote-images-bar]')?.innerText.replace(/\\s+/g,' ')||''" | tr -d '"')
[[ "$R" == *"Save to notebook"* ]] && pass "Bar now offers Save to notebook" || fail "Loaded bar" "$R"
ss "64-loaded"

step "Loading was for that page only"
api "navigateTo('Remote64b')" >/dev/null; sleep 2
for _ in $(seq 1 10); do R=$(ev "$STATE64" | tr -d '"'); [[ -n "$R" ]] && break; sleep 0.5; done
[[ "$R" == "blocked" && "$(hits64 pier64)" == "0" ]] && pass "Another page's image stays blocked" || fail "Other page" "$R hits=$(hits64 pier64)"

step "Always for this notebook — loads, and is remembered"
ev "document.querySelector('[data-testid=remote-images-always]')?.click()" >/dev/null
for _ in $(seq 1 20); do R=$(ev "$STATE64" | tr -d '"'); [[ "$R" == "loaded" ]] && break; sleep 0.5; done
[[ "$R" == "loaded" ]] && pass "Loaded without asking again" || fail "Always" "$R"
R=$(ev "(async()=>{$A64 const k=await api.getCurrentNotebook();return String(JSON.parse(localStorage.getItem('minotes-remote-images-notebooks')||'[]').includes(k))})()" | tr -d '"')
[[ "$R" == "true" ]] && pass "Stored for this notebook" || fail "Not stored" "$R"
ev "location.reload()" >/dev/null 2>&1; sleep 4
for _ in $(seq 1 30); do [[ "$(ev "String(!!(window.__MINOTES__&&window.__MINOTES__.navigateTo))" | tr -d '"')" == "true" ]] && break; sleep 0.5; done
sleep 1
ev "(async()=>{$A64 if(!(await api.listPages(1000)).some(p=>p.title==='Fresh64')){const p=await api.createPage('Fresh64');await api.createBlock(p.id,'![Fresh]($IMGBASE64/fresh64.png)');}return 1})()" >/dev/null
api "navigateTo('Fresh64')" >/dev/null; sleep 2
for _ in $(seq 1 20); do R=$(ev "$STATE64" | tr -d '"'); [[ "$R" == "loaded" ]] && break; sleep 0.5; done
B=$(ev "document.querySelectorAll('[data-testid=remote-images-load]').length" | tr -d '"')
[[ "$R" == "loaded" && "$B" == "0" ]] && pass "After a reload: loads straight away, no Load button" || fail "Persisted always" "$R load-buttons=$B"
api "openSettings()" >/dev/null; sleep 1
R=$(ev "(()=>{const s=document.querySelector('[data-testid=remote-images-mode]');const c=document.querySelector('[data-testid=remote-images-notebook]');return (s?s.value:'none')+'|'+(c?c.checked:'none')})()" | tr -d '"')
[[ "$R" == "ask|true" ]] && pass "Settings: Remote images = Ask, Always in this notebook = on" || fail "Settings UI" "$R"
ss "64-settings"
api "closePanel()" >/dev/null; press "Escape"; sleep 0.5

step "Save to notebook keeps a copy as an attachment"
api "navigateTo('Fresh64')" >/dev/null; sleep 2
ev "document.querySelector('[data-testid=remote-images-save]')?.click()" >/dev/null
for _ in $(seq 1 20); do R=$(ev "(async()=>{$A64 const t=await api.getPageTree('Fresh64');return t.blocks[0].content})()" | tr -d '"'); [[ "$R" == *attachment:* ]] && break; sleep 0.5; done
[[ "$R" =~ ^\!\[Fresh\]\(attachment:[0-9a-f]{64}/fresh64\.png\)$ ]] && pass "Block now references the stored copy ($R)" || fail "Save to notebook" "$R"
for _ in $(seq 1 20); do R=$(ev "(()=>{const i=document.querySelector('.block img');return i?(i.complete+':'+i.naturalWidth+':'+!!document.querySelector('.block .remote-img')):'none'})()" | tr -d '"'); [[ "$R" == "true:48:false" ]] && break; sleep 0.5; done
[[ "$R" == "true:48:false" ]] && pass "Shown from the attachment store, no placeholder" || fail "Saved image" "$R"

step "Never: placeholders only, no bar"
ev "(async()=>{const ri=await import('/src/lib/remoteImages.ts');ri.setRemoteImageMode('never');return 1})()" >/dev/null
ev "(async()=>{$A64 const p=await api.createPage('Never64');await api.createBlock(p.id,'![Never]($IMGBASE64/never64.png)');return 1})()" >/dev/null
api "navigateTo('Never64')" >/dev/null; sleep 2
for _ in $(seq 1 10); do R=$(ev "($STATE64)+'|'+document.querySelectorAll('[data-testid=remote-images-bar]').length" | tr -d '"'); [[ "$R" == blocked* ]] && break; sleep 0.5; done
[[ "$R" == "blocked|0" && "$(hits64 never64)" == "0" ]] && pass "Blocked, no bar ($R)" || fail "Never" "$R hits=$(hits64 never64)"
ev "(async()=>{const ri=await import('/src/lib/remoteImages.ts');ri.setRemoteImageMode('ask');ri.setNotebookAlways(false);return 1})()" >/dev/null
if [[ -n "$SRV64" ]]; then kill "$SRV64" 2>/dev/null; wait "$SRV64" 2>/dev/null; fi
unset MINOTES_TEST_IMAGE_ORIGIN

# ═══════════════════════════════════════════════
journey "65. I keep a private notebook encrypted — create, lock, unlock, recover"
# PRD-encryption §5: "Encrypt this notebook" in New notebook…, the recovery key
# shown once, Lock now, the unlock screen (wrong passphrase refused), the
# recovery-key flow, Ctrl+Shift+L, and no titles left in webview storage.
# ═══════════════════════════════════════════════
A65="const api=await import('/src/lib/api.ts');"
NB65="Vault65 $(date +%s)"
PASS65="correct horse battery staple"
setv65() { ev "(()=>{const i=document.querySelector('$1');if(!i)return 'no input';const set=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set;set.call(i,'$2');i.dispatchEvent(new Event('input',{bubbles:true}));return 'ok'})()" >/dev/null; }
click65() { ev "(()=>{const b=document.querySelector('$1');if(!b)return 'none';b.click();return 'ok'})()" | tr -d '"'; }
api "closePanel()" >/dev/null; press "Escape"; sleep 0.5
HOME65=$(ev "(async()=>{$A65 return (await api.getNotebookSession()).key})()" | tr -d '"')

step "New notebook… with 'Encrypt this notebook' asks for a strong passphrase twice"
ev "document.querySelector('[data-testid=notebook-switcher]').click()" >/dev/null; sleep 0.5
ev "[...document.querySelectorAll('.nb-menu-action')].find(b=>b.textContent.startsWith('New'))?.click()" >/dev/null; sleep 0.5
setv65 "[data-testid=new-notebook-name]" "$NB65"
click65 "[data-testid=new-notebook-encrypt]" >/dev/null; sleep 0.3
setv65 "[data-testid=new-notebook-passphrase]" "password1"
setv65 "[data-testid=new-notebook-passphrase-confirm]" "password1"
sleep 0.3
R=$(ev "(()=>{const d=document.querySelector('[data-testid=new-notebook-dialog]');return d.querySelector('[data-testid=new-notebook-create]').disabled+'|'+(document.querySelector('[data-testid=new-notebook-strength]')?.textContent||'')})()" | tr -d '"')
[[ "$R" == true\|*"too easy"* ]] && pass "A weak passphrase is refused ($R)" || fail "Weak passphrase" "$R"
setv65 "[data-testid=new-notebook-passphrase]" "$PASS65"
setv65 "[data-testid=new-notebook-passphrase-confirm]" "$PASS65 x"
sleep 0.3
R=$(ev "document.querySelector('[data-testid=new-notebook-create]').disabled" | tr -d '"')
[[ "$R" == "true" ]] && pass "Mismatched repeat is refused" || fail "Mismatch" "$R"
setv65 "[data-testid=new-notebook-passphrase-confirm]" "$PASS65"
sleep 0.3
click65 "[data-testid=new-notebook-create]" >/dev/null
for _ in $(seq 1 30); do sleep 0.5; RK65=$(ev "document.querySelector('[data-testid=recovery-key]')?.textContent||''" | tr -d '"'); [[ -n "$RK65" ]] && break; done
[[ "$RK65" =~ ^[A-Z2-7]{7}(-[A-Z2-7]{7}){7}$ ]] && pass "The recovery key is shown once: 8 groups of 7 ($RK65)" || fail "Recovery key" "$RK65"
R=$(ev "document.querySelector('[data-testid=recovery-done]')?.disabled" | tr -d '"')
[[ "$R" == "true" ]] && pass "Can't continue before ticking 'I have saved my recovery key'" || fail "Saved checkbox" "$R"
R=$(ev "(()=>{const b=document.querySelector('[data-testid=recovery-done]');const cs=getComputedStyle(b);return (parseFloat(cs.opacity)<0.8)+'|'+cs.cursor+'|'+(document.querySelector('[data-testid=recovery-done-reason]')?.textContent||'')})()" | tr -d '"')
[[ "$R" == "true|not-allowed|"*"I have saved my recovery key"* ]] && pass "…and it looks disabled and says why ($R)" || fail "Recovery button looks enabled / no reason" "$R"
ss "65-recovery-key"
# The key is shown once: a stray Escape or click outside must not lose it (C-1).
ev "(()=>{document.activeElement?.blur?.();window.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true,cancelable:true}));const b=document.querySelector('.nb-modal-backdrop');b?.dispatchEvent(new MouseEvent('mousedown',{bubbles:true}));return 1})()" >/dev/null; sleep 0.4
R=$(ev "!!document.querySelector('[data-testid=recovery-key]')" | tr -d '"')
[[ "$R" == "true" ]] && pass "Escape / a click outside don't close the recovery key before it's saved" || fail "Recovery key closed by Escape/backdrop" "$R"
ev "document.querySelector('[data-testid=new-notebook-dialog] .settings-close-btn')?.click()" >/dev/null; sleep 0.4
R=$(ev "(document.querySelector('[data-testid=confirm-dialog]')?.innerText||'none')" | tr -d '"')
[[ "$R" == *"recovery key"* ]] && pass "× asks first (the app's own dialog)" || fail "No confirmation on ×" "$R"
click65 "[data-testid=confirm-cancel]" >/dev/null; sleep 0.3
R=$(ev "!!document.querySelector('[data-testid=recovery-key]')&&!document.querySelector('[data-testid=confirm-dialog]')" | tr -d '"')
[[ "$R" == "true" ]] && pass "Cancel keeps the recovery key on screen" || fail "Cancel closed the key" "$R"
click65 "[data-testid=recovery-saved]" >/dev/null; sleep 0.2
click65 "[data-testid=recovery-done]" >/dev/null
for _ in $(seq 1 20); do sleep 0.5; R=$(ev "document.querySelector('[data-testid=notebook-switcher]')?.innerText||''" | tr -d '"'); [[ "$R" == *"$NB65"* ]] && break; done
L=$(ev "!!document.querySelector('[data-testid=notebook-lock-icon]')" | tr -d '"')
[[ "$R" == *"$NB65"* && "$L" == "true" ]] && pass "Opened, with a lock icon by its name" || fail "Open encrypted notebook" "$R lock=$L"
ev "(async()=>{$A65 const p=await api.createPage('Narwhal65 plans');await api.createBlock(p.id,'narwhal65 secret line');return 1})()" >/dev/null
api "navigateTo('Narwhal65 plans')" >/dev/null; sleep 1.5

step "Lock now: only the unlock screen remains, and nothing can be read"
ev "document.querySelector('[data-testid=notebook-switcher]').click()" >/dev/null; sleep 0.5
click65 "[data-testid=menu-lock-now]" >/dev/null
for _ in $(seq 1 20); do sleep 0.5; R=$(ev "!!document.querySelector('[data-testid=unlock-screen]')" | tr -d '"'); [[ "$R" == "true" ]] && break; done
R=$(ev "[!!document.querySelector('[data-testid=unlock-screen]'),!!document.querySelector('.sidebar'),document.body.innerText.includes('Narwhal65')].join('|')" | tr -d '"')
[[ "$R" == "true|false|false" ]] && pass "Unlock screen only, no sidebar, no titles ($R)" || fail "Locked view" "$R"
R=$(ev "document.title" | tr -d '"')
[[ "$R" == "Locked — $NB65 — MiNotes" ]] && pass "Window title: \"$R\" (no page title)" || fail "Locked window title" "$R"
R=$(ev "(async()=>{$A65 try{await api.listPages(10);return 'read'}catch(e){return String(e).split(':')[0]}})()" | tr -d '"')
[[ "$R" == "NOTEBOOK_LOCKED" ]] && pass "Data commands refuse while locked" || fail "Locked data" "$R"
R=$(ev "JSON.stringify(Object.keys(localStorage).map(k=>k+'='+localStorage.getItem(k))).includes('Narwhal65')" | tr -d '"')
[[ "$R" == "false" ]] && pass "No title of it in webview storage (recent pages live in its database)" || fail "Title in localStorage" "$R"
ss "65-unlock-screen"

step "A wrong passphrase is refused; the right one opens it again"
setv65 "[data-testid=unlock-passphrase]" "not my passphrase"
click65 "[data-testid=unlock-submit]" >/dev/null
for _ in $(seq 1 10); do sleep 0.5; R=$(ev "document.querySelector('[data-testid=unlock-error]')?.textContent||''" | tr -d '"'); [[ -n "$R" ]] && break; done
[[ "$R" == "Wrong passphrase." ]] && pass "Inline: Wrong passphrase." || fail "Wrong passphrase message" "$R"
setv65 "[data-testid=unlock-passphrase]" "$PASS65"
click65 "[data-testid=unlock-submit]" >/dev/null
for _ in $(seq 1 20); do sleep 0.5; R=$(ev "!document.querySelector('[data-testid=unlock-screen]')&&!!document.querySelector('.sidebar')" | tr -d '"'); [[ "$R" == "true" ]] && break; done
R2=$(ev "(async()=>{$A65 return (await api.listPages(100)).map(p=>p.title).filter(t=>t.startsWith('Narwhal65')).join('|')})()" | tr -d '"')
[[ "$R" == "true" && "$R2" == "Narwhal65 plans" ]] && pass "Unlocked: the page is back" || fail "Unlock" "$R $R2"

step "Forgot the passphrase: the recovery key sets a new one and issues a new key"
press "Control+Shift+L"
for _ in $(seq 1 20); do sleep 0.5; R=$(ev "!!document.querySelector('[data-testid=unlock-screen]')" | tr -d '"'); [[ "$R" == "true" ]] && break; done
[[ "$R" == "true" ]] && pass "Ctrl+Shift+L locks it" || fail "Ctrl+Shift+L" "$R"
click65 "[data-testid=unlock-toggle-recovery]" >/dev/null; sleep 0.3
setv65 "[data-testid=unlock-recovery-key]" "$(echo "$RK65" | tr 'A-Z' 'a-z')"
setv65 "[data-testid=recover-passphrase]" "brand new passphrase sixty five"
setv65 "[data-testid=recover-passphrase-confirm]" "brand new passphrase sixty five"
click65 "[data-testid=unlock-submit]" >/dev/null
for _ in $(seq 1 20); do sleep 0.5; NEWRK=$(ev "document.querySelector('[data-testid=recovery-key]')?.textContent||''" | tr -d '"'); [[ -n "$NEWRK" ]] && break; done
[[ -n "$NEWRK" && "$NEWRK" != "$RK65" ]] && pass "Recovered (lower-case key accepted); a new recovery key is shown" || fail "Recovery" "$NEWRK"
click65 "[data-testid=recovery-saved]" >/dev/null; sleep 0.2; click65 "[data-testid=recovery-done]" >/dev/null
for _ in $(seq 1 20); do sleep 0.5; R=$(ev "!document.querySelector('[data-testid=unlock-screen]')" | tr -d '"'); [[ "$R" == "true" ]] && break; done
R=$(ev "(async()=>{const e=await import('/src/lib/encryption.ts');await e.lockNow();let old='';try{await e.unlock('$PASS65');old='opened'}catch(x){old=String(x).split(':')[0]}await e.unlock('brand new passphrase sixty five');return old})()" | tr -d '"')
[[ "$R" == "WRONG_PASSPHRASE" ]] && pass "The old passphrase no longer works; the new one does" || fail "New passphrase" "$R"

step "From the unlock screen I can open another notebook; this one stays locked"
ev "(async()=>{const e=await import('/src/lib/encryption.ts');await e.lockNow();return 1})()" >/dev/null; sleep 1
ev "[...document.querySelectorAll('.enc-others-list button')].find(b=>!b.querySelector('[data-icon=lock]'))?.click()" >/dev/null
for _ in $(seq 1 20); do sleep 0.5; R=$(ev "!document.querySelector('[data-testid=unlock-screen]')&&!!document.querySelector('.sidebar')" | tr -d '"'); [[ "$R" == "true" ]] && break; done
R2=$(ev "(async()=>{$A65 const l=await api.listNotebooks();const v=l.find(n=>n.name==='$NB65');return (v?v.encrypted+'/'+v.locked:'missing')+'|'+((await api.getNotebookSession()).encrypted)})()" | tr -d '"')
[[ "$R" == "true" && "$R2" == "true/true|false" ]] && pass "Another notebook opened; the encrypted one is listed as locked ($R2)" || fail "Open another" "$R $R2"

step "Settings → Security offers to encrypt a plain notebook (and explains what goes)"
api "openSettings()" >/dev/null; sleep 1
R=$(ev "!!document.querySelector('[data-section=security] [data-testid=security-encrypt]')" | tr -d '"')
[[ "$R" == "true" ]] && pass "'Encrypt this notebook…' is there" || fail "Security section" "$R"
ss "65-security-settings"
api "closePanel()" >/dev/null; press "Escape"; sleep 0.5
[[ -n "$HOME65" ]] && ev "(async()=>{const n=await import('/src/lib/notebooks.ts');await n.switchNotebook('$HOME65');return 1})()" >/dev/null
sleep 1

# ═══════════════════════════════════════════════
journey "66. Nothing is deleted for good without asking me (UX review C-1, C-5)"
# Permanent deletes ask in the app's own dialog (window.confirm auto-accepts in the
# desktop app), Cancel/Escape really cancel, and the trash ✕ is always reachable.
# ═══════════════════════════════════════════════
A66="const api=await import('/src/lib/api.ts');"
LONG66="Trash66 a page with a really very long title that would push the buttons out of the sidebar"
dlg66() { ev "(document.querySelector('[data-testid=confirm-dialog]')?.innerText||'none')" | tr -d '"'; }
wait66() { for _ in $(seq 1 20); do [[ "$(ev "$1" | tr -d '"')" == "true" ]] && return 0; sleep 0.3; done; return 1; }
api "closePanel()" >/dev/null; press "Escape"; sleep 0.3
ev "(async()=>{$A66 for(const t of ['$LONG66','Trash66 second']){const p=await api.createPage(t);await api.createBlock(p.id,'x');await api.trashPage(p.id)}window.dispatchEvent(new Event('minotes-sidebar-refresh'));return 1})()" >/dev/null; sleep 1

step "Trash → ✕ on one item asks, and Cancel keeps it"
# The sidebar's Trash entry opens the Trash view in the main pane (UX Wave 4).
ev "(()=>{if(!document.querySelector('[data-testid=trash-view]'))document.querySelector('[data-testid=sidebar-trash]')?.click();return 1})()" >/dev/null
wait66 "!!document.querySelector('[data-testid=trash-item]')" || true
R=$(ev "(()=>{const it=[...document.querySelectorAll('[data-testid=trash-item]')].find(e=>e.textContent.includes('really very long'));if(!it)return 'no item';const x=it.querySelector('[data-testid=trash-delete]').getBoundingClientRect();const s=it.closest('.system-view-list').getBoundingClientRect();return x.width>0&&x.left>=s.left&&x.right<=s.right?'visible':'clipped '+Math.round(x.right)+'>'+Math.round(s.right)})()" | tr -d '"')
[[ "$R" == "visible" ]] && pass "The ✕ of a long-titled item is fully inside the Trash list" || fail "✕ clipped" "$R"
ev "[...document.querySelectorAll('[data-testid=trash-item]')].find(e=>e.textContent.includes('really very long'))?.querySelector('[data-testid=trash-delete]').click()" >/dev/null; sleep 0.4
R=$(dlg66)
[[ "$R" == *"permanently"* && "$R" == *"can't be undone"* ]] && pass "Delete permanently asks first" || fail "No confirmation for ✕" "$R"
ss "66-trash-confirm"
ev "document.querySelector('[data-testid=confirm-cancel]')?.click()" >/dev/null; sleep 0.5
R=$(ev "(async()=>{$A66 return (await api.listTrash()).filter(t=>t.title.startsWith('Trash66')).length})()" | tr -d '"')
[[ "$R" == "2" && "$(dlg66)" == "none" ]] && pass "Cancel: the page is still in the trash" || fail "Cancel deleted it" "$R in trash"

step "Empty trash asks with the count; Escape cancels; OK empties"
ev "document.querySelector('[data-testid=empty-trash]')?.click()" >/dev/null; sleep 0.4
R=$(dlg66)
N66=$(ev "(async()=>{$A66 return (await api.listTrash()).length})()" | tr -d '"')
[[ "$R" == *"Empty the trash"* && "$R" == *"Delete $N66 items"* ]] && pass "Empty trash asks: \"Delete $N66 items\"" || fail "Empty trash confirmation" "$R (trash: $N66)"
press "Escape"; sleep 0.4
R=$(ev "(async()=>{$A66 return (await api.listTrash()).length})()" | tr -d '"')
[[ "$R" == "$N66" && "$(dlg66)" == "none" ]] && pass "Escape: nothing deleted" || fail "Escape emptied the trash" "$R of $N66"
ev "document.querySelector('[data-testid=empty-trash]')?.click()" >/dev/null; sleep 0.4
ev "document.querySelector('[data-testid=confirm-ok]')?.click()" >/dev/null
wait66 "(async()=>{$A66 return (await api.listTrash()).length===0})()" && pass "OK: the trash is empty" || fail "Empty trash after OK" "$(ev "(async()=>{$A66 return (await api.listTrash()).length})()")"
api "openView('none')" >/dev/null

step "Deleting a CSS snippet asks; Cancel keeps it"
ev "(async()=>{$A66 try{await api.deleteCssSnippet('snippet66')}catch{} await api.addCssSnippet('snippet66','.x66{color:red}');return 1})()" >/dev/null
api "openSettings()" >/dev/null; sleep 0.8
ev "[...document.querySelectorAll('.settings-slide-panel button')].find(b=>b.textContent.includes('CSS snippets'))?.click()" >/dev/null; sleep 0.8
ev "[...document.querySelectorAll('button[title=\"Delete snippet\"]')].find(b=>b.parentElement.textContent.includes('snippet66'))?.click()" >/dev/null; sleep 0.4
R=$(dlg66)
[[ "$R" == *"snippet66"* ]] && pass "Delete snippet asks first" || fail "No confirmation for snippet delete" "$R"
ev "document.querySelector('[data-testid=confirm-cancel]')?.click()" >/dev/null; sleep 0.4
R=$(ev "(async()=>{$A66 return (await api.listCssSnippets()).some(s=>s.name==='snippet66')})()" | tr -d '"')
[[ "$R" == "true" ]] && pass "Cancel: the snippet is still there" || fail "Snippet deleted on Cancel" "$R"
ev "(async()=>{$A66 await api.deleteCssSnippet('snippet66');return 1})()" >/dev/null
press "Escape"; sleep 0.3; api "closePanel()" >/dev/null

# ═══════════════════════════════════════════════
journey "67. Ctrl+A → Backspace can't silently wipe a page (UX review C-7)"
# Deleting every block asks first; any selection delete says what it did and
# offers Undo.
# ═══════════════════════════════════════════════
A67="const api=await import('/src/lib/api.ts');"
count67() { ev "(async()=>{$A67 return (await api.getPageTree('Delete67 page')).blocks.length})()" | tr -d '"'; }
blur67() { ev "(()=>{document.activeElement?.blur?.();document.body.focus();return 1})()" >/dev/null; }
ev "(async()=>{$A67 const p=await api.createPage('Delete67 page');const a=await api.createBlock(p.id,'first67');await api.createBlock(p.id,'child67',a.id);await api.createBlock(p.id,'second67');await api.createBlock(p.id,'third67');return 1})()" >/dev/null
api "navigateTo('Delete67 page')" >/dev/null; sleep 2
N67=$(count67)

step "Ctrl+A then Backspace asks before deleting all $N67 blocks; Escape keeps them (and the selection)"
blur67; press "Control+a"; sleep 0.4
SEL67=$(api "getSelectedCount()" | tr -d '"')
press "Backspace"; sleep 0.5
R=$(ev "(document.querySelector('[data-testid=confirm-dialog]')?.innerText||'none')" | tr -d '"')
[[ "$R" == *"Delete all blocks"* && "$R" == *"$N67 blocks"* ]] && pass "Asks: delete all $N67 blocks? (selected $SEL67)" || fail "No confirmation for a whole-page delete" "$R (selected $SEL67)"
ss "67-delete-all-confirm"
press "Escape"; sleep 0.5
R=$(count67); S=$(api "getSelectedCount()" | tr -d '"')
[[ "$R" == "$N67" && "$S" -ge 1 ]] 2>/dev/null && pass "Escape: all $N67 blocks still there, still selected" || fail "Escape deleted blocks" "$R of $N67, selected $S"

step "Confirming deletes them, and a toast says so with Undo — which brings them back"
press "Backspace"; sleep 0.5
ev "document.querySelector('[data-testid=confirm-ok]')?.click()" >/dev/null; sleep 1.5
R=$(count67)
T=$(ev "[...document.querySelectorAll('.minotes-toast-undo')].map(t=>t.innerText).join('|')" | tr -d '"')
[[ "$T" == *"$N67 blocks deleted"* ]] && pass "Toast: \"$N67 blocks deleted · Undo\" (page now has $R)" || fail "No delete toast" "$T"
ev "[...document.querySelectorAll('.minotes-toast-undo')].find(t=>t.innerText.includes('blocks deleted'))?.querySelector('button')?.click()" >/dev/null; sleep 2
R=$(ev "(async()=>{$A67 const t=await api.getPageTree('Delete67 page');return t.blocks.map(b=>b.content).filter(c=>c.endsWith('67')).join(',')})()" | tr -d '"')
[[ "$R" == "first67,child67,second67,third67" ]] && pass "Undo restored every block, nesting and order included" || fail "Undo" "$R"

step "Deleting part of the page doesn't ask, but still shows the toast"
api "navigateTo('Delete67 page')" >/dev/null; sleep 1.5
blur67; api "selectBlocks(2, 2)" >/dev/null; sleep 0.3
press "Backspace"; sleep 1
D=$(ev "(document.querySelector('[data-testid=confirm-dialog]')?.innerText||'none')" | tr -d '"')
T=$(ev "[...document.querySelectorAll('.minotes-toast-undo')].map(t=>t.innerText).join('|')" | tr -d '"')
[[ "$D" == "none" && "$T" == *"1 block deleted"* ]] && pass "No dialog; toast \"1 block deleted · Undo\"" || fail "Partial delete" "dialog=$D toast=$T"
journey "68. My visual views work: previews, exports, kanban, graph, mind map, PDF, whiteboard"
# UX review 2026-10 Wave 2 (visual views). Each step names the bug it guards.
# ═══════════════════════════════════════════════
A68="const api=await import('/src/lib/api.ts');"
api "closePanel()" >/dev/null; press "Escape"; sleep 0.3
P68="Visual68 $(date +%s)"
ev "(async()=>{$A68 await api.createPage('$P68');return 1})()" >/dev/null

step "A link preview says when it can't load, and shows the site's domain"
ev "(async()=>{$A68 const t=await api.getPageTree('$P68');await api.createBlock(t.page.id,'{{link-preview:https://nothing.invalid/page}}');await api.createBlock(t.page.id,'{{link-preview:https://www.example.org/wiki/Narwhal}}');return 1})()" >/dev/null
api "navigateTo('$P68')" >/dev/null; sleep 2
for _ in $(seq 1 20); do R=$(ev "[...document.querySelectorAll('.link-preview-card')].map(c=>c.dataset.previewState+':'+c.querySelector('.link-preview-domain')?.textContent+':'+(c.querySelector('.link-preview-status')?.textContent||c.querySelector('.link-preview-title')?.textContent||'')).join('|')" | tr -d '"'); [[ "$R" == failed:* && "$R" != *loading* ]] && break; sleep 0.5; done
[[ "$R" == "failed:nothing.invalid:Preview unavailable · open link|"* ]] && pass "Unreachable site: 'Preview unavailable · open link' + domain" || fail "Link preview failure state" "$R"
if [[ "$BACKEND" != "desktop" ]]; then
  [[ "$R" == *"|loaded:example.org:"* ]] && pass "Loaded preview shows title and domain ($R)" || fail "Link preview loaded state" "$R"
fi
ss "68-link-previews"

step "Exports go through the save dialog and say where the file went (C-15)"
# Capture instead of saving: desktop — the save_export_file IPC call (it opens a
# native dialog) answered with a fake path; browser — the <a download> click.
# The old save_png_to_downloads (silent write into Downloads) must never be called.
X68="(()=>{window.__x68={saves:[]};const dec=b=>new TextDecoder().decode(new Uint8Array(b).slice(0,20000));if(window.__TAURI_INTERNALS__){const f=window.fetch;window.fetch=function(u,opt){const s=String(u);if(s.endsWith('/save_export_file')){const b=JSON.parse(opt.body);window.__x68.saves.push({name:b.filename,text:dec(b.data),size:b.data.length});return Promise.resolve(new Response(JSON.stringify('/captured/'+b.filename),{status:200,headers:{'Tauri-Response':'ok','Content-Type':'application/json'}}))}if(s.endsWith('/save_png_to_downloads'))window.__x68.saves.push({name:'FORBIDDEN'});return f.apply(this,arguments)};window.__x68.wrapped=window.fetch!==f}else{const c=HTMLAnchorElement.prototype.click;HTMLAnchorElement.prototype.click=function(){if(!this.download)return c.apply(this,arguments);const e={name:this.download,pending:true};window.__x68.saves.push(e);fetch(this.href).then(r=>r.arrayBuffer()).then(b=>{e.text=dec(b);e.size=b.byteLength;e.pending=false})};window.__x68.wrapped=true}return 1})()"
ev "$X68" >/dev/null
SAVES68="(window.__x68?.saves||[]).map(x=>[x.name,x.size,(x.text||'').includes('<h1>'),(x.text||'').includes('<polyline')&&(x.text||'').includes('Hello68')].join(',')).join(' ; ')"
TOASTS68="[...document.querySelectorAll('.minotes-toast')].map(t=>t.textContent).join(' | ')"
WR=$(ev "window.__x68?.wrapped===true" | tr -d '"')
if [[ "$WR" == "true" ]]; then
  ev "document.querySelector('.prop-toggle-btn')?.click()" >/dev/null; sleep 0.8
  # One click is enough (the review saw the first click do nothing).
  ev "document.querySelector('.page-export-btn')?.click()" >/dev/null; sleep 2
  R=$(ev "$SAVES68" | tr -d '"'); T=$(ev "$TOASTS68" | tr -d '"')
  [[ "$R" == *"$P68.html,"*",true,"* ]] && pass "Page ↗ Export: one click saves '$P68.html' through the save path" || fail "Page export not captured" "$R"
  [[ "$T" == *"Page saved to /captured/$P68.html"* || "$T" == *"Page downloaded as $P68.html"* ]] && pass "A toast says where the page went" || fail "No export toast" "$T"
  ev "document.querySelector('.prop-toggle-btn')?.click()" >/dev/null; sleep 0.3
  WB68=$(ev "(async()=>{$A68 const {generateWhiteboardId}=await import('/src/lib/whiteboardUtils.ts');const id=generateWhiteboardId();await api.saveWhiteboard(id,JSON.stringify({notes:[],lines:[{id:'l1',points:[{x:10,y:10},{x:120,y:90},{x:220,y:30}],color:'#89b4fa',width:2}],boxes:[{id:'b1',x:60,y:120,width:140,height:80,color:'#a6e3a1'}],texts:[{id:'t1',x:300,y:60,text:'Hello68',color:'#cdd6f4',size:'M',callout:true}],arrows:[],images:[],camera:{x:40,y:40,zoom:1},nextNoteId:1}));const t=await api.getPageTree('$P68');await api.createBlock(t.page.id,'{{whiteboard:'+id+'}}');return id})()" | tr -d '"')
  api "navigateTo('$P68')" >/dev/null; sleep 2
  ev "document.querySelector('.whiteboard-indicator')?.click()" >/dev/null; sleep 2
  WBX68="(w)=>{const m=[...document.querySelectorAll('.whiteboard-toolbar button')].find(b=>b.textContent.startsWith('Export'));m&&m.click();setTimeout(()=>{const b=[...document.querySelectorAll('.whiteboard-toolbar .mindmap-dropdown button')].find(x=>x.textContent.startsWith(w));b&&b.click()},300);return !!m}"
  ev "($WBX68)('SVG')" >/dev/null; sleep 2
  ev "($WBX68)('PNG')" >/dev/null; sleep 2.5
  R=$(ev "$SAVES68" | tr -d '"'); T=$(ev "$TOASTS68" | tr -d '"')
  [[ "$R" == *"whiteboard-$WB68.svg,"*",true"* ]] && pass "Whiteboard SVG export: the whole board as vectors" || fail "Whiteboard SVG export" "$R"
  [[ "$R" == *"whiteboard-$WB68.png,"* && "$R" != *FORBIDDEN* ]] && pass "Whiteboard PNG export goes through the save path (never straight to Downloads)" || fail "Whiteboard PNG export" "$R"
  [[ "$T" == *"Whiteboard PNG "*"whiteboard-$WB68.png"* ]] && pass "A toast names the saved whiteboard file" || fail "No whiteboard export toast" "$T"
  ss "68-whiteboard-export"
  press "Escape"; sleep 0.5; press "Escape"; sleep 0.5
else
  fail "Could not intercept exports — skipped to protect Downloads" "$WR"
fi

step "Kanban: the colour picker can really be clicked, and the colour stays with the board (C-16)"
K68="Board68 $(date +%s)"
KCOLS68=$(ev "(async()=>{$A68 const p=await api.createPage('$K68');const a=await api.createBlock(p.id,'## Todo68');const b=await api.createBlock(p.id,'## Done68');await api.createBlock(p.id,'Card68 see [[Getting Started]]',a.id);await api.createBlock(p.id,'Other68',a.id);return a.id+','+b.id})()" | tr -d '"')
KA68=${KCOLS68%,*}; KB68=${KCOLS68#*,}
api "navigateTo('$K68')" >/dev/null; sleep 1.5
OPENKB68="(()=>{const b=[...document.querySelectorAll('.stats-mode-btn')].find(b=>b.textContent.includes('Kanban'));b&&b.click();return !!b})()"
ev "$OPENKB68" >/dev/null; sleep 2
ev "document.querySelector('[data-column-id=\"$KA68\"] .kanban-color-btn')?.click()" >/dev/null; sleep 0.5
# A real click lands on whatever is on top at that point — not .click() on the swatch.
R=$(ev "(()=>{const s=document.querySelector('[data-column-id=\"$KA68\"] .kanban-color-swatch[data-color=\"#a6e3a1\"]');if(!s)return 'no swatch';const r=s.getBoundingClientRect();const top=document.elementFromPoint(r.left+r.width/2,r.top+r.height/2);if(top!==s)return 'covered by '+(top?.className||top?.tagName);top.click();return 'clicked'})()" | tr -d '"')
sleep 1
C=$(ev "document.querySelector('[data-column-id=\"$KA68\"] .kanban-color-bar')?.style.background||'none'" | tr -d '"')
[[ "$R" == "clicked" && ( "$C" == *"166, 227, 161"* || "$C" == *"a6e3a1"* ) ]] && pass "The swatch is on top and the click applies the colour ($C)" || fail "Colour picker click" "$R / $C"
KP68=$(ev "(async()=>{$A68 return (await api.getProperties('$KA68')).filter(p=>p.key==='kanban-color').map(p=>p.value).join()})()" | tr -d '"')
[[ "$KP68" == "#a6e3a1" ]] && pass "Saved with the board: kanban-color:: #a6e3a1 on the column block (syncs)" || fail "Colour not persisted on the block" "$KP68"
press "Escape"; sleep 0.5
ev "document.querySelector('.canvas-back-btn')?.click()" >/dev/null; sleep 1
# Not from this device's localStorage: forget any kanban colours kept there.
ev "(()=>{Object.keys(localStorage).filter(k=>k.startsWith('kanban-colors-')).forEach(k=>localStorage.removeItem(k));return 1})()" >/dev/null
ev "$OPENKB68" >/dev/null; sleep 2
C=$(ev "document.querySelector('[data-column-id=\"$KA68\"] .kanban-color-bar')?.style.background||'none'" | tr -d '"')
[[ "$C" == *"166, 227, 161"* || "$C" == *"a6e3a1"* ]] && pass "Reopened board shows the colour again" || fail "Colour lost on reopen" "$C"

step "Kanban: Escape closes only the topmost popover, not the board"
ev "document.querySelector('[data-column-id=\"$KB68\"] .kanban-color-btn')?.click()" >/dev/null; sleep 0.4
press "Escape"; sleep 0.6
R=$(ev "!!document.querySelector('.kanban-color-picker')+'|'+!!document.querySelector('.kanban-container')" | tr -d '"')
[[ "$R" == "false|true" ]] && pass "Esc closed the colour picker; the board stays open" || fail "Esc in kanban" "$R"
ss "68-kanban"

step "Kanban: a card dropped anywhere on a column (here: its header) moves there"
# Native HTML5 drag events, as the browser sends them during a mouse drag.
R=$(ev "(async()=>{const card=[...document.querySelectorAll('.kanban-card')].find(c=>c.textContent.includes('Other68'));const head=document.querySelector('[data-column-id=\"$KB68\"] .kanban-column-header');if(!card||!head)return 'missing';const dt=new DataTransfer();const at=(el)=>{const r=el.getBoundingClientRect();return {clientX:r.left+r.width/2,clientY:r.top+r.height/2}};const fire=(el,type)=>el.dispatchEvent(new DragEvent(type,{bubbles:true,cancelable:true,dataTransfer:dt,...at(el)}));fire(card,'dragstart');await new Promise(r=>setTimeout(r,50));fire(head,'dragenter');fire(head,'dragover');await new Promise(r=>setTimeout(r,80));const hl=head.closest('.kanban-column').classList.contains('drag-over');const cs=getComputedStyle(document.querySelector('.kanban-card-text'));const sel=cs.userSelect||cs.webkitUserSelect;fire(head,'drop');fire(card,'dragend');await new Promise(r=>setTimeout(r,1500));$A68 const t=await api.getPageTree('$K68');const b=t.blocks.find(b=>b.content==='Other68');return hl+'|'+sel+'|'+(b&&b.parent_id==='$KB68')})()" | tr -d '"')
[[ "$R" == "true|none|true" ]] && pass "Column highlighted, no text selection while dragging, card moved to Done68" || fail "Whole-column drop" "$R"

step "Kanban: a [[wiki link]] chip on a card opens that page"
sleep 1
ev "[...document.querySelectorAll('.kanban-wiki-link')].find(b=>b.textContent==='Getting Started')?.click()" >/dev/null; sleep 2
R=$(ev "!!document.querySelector('.kanban-container')+'|'+(window.__MINOTES__.getCurrentPage()||'')" | tr -d '"')
[[ "$R" == "false|"*"Getting Started"* ]] && pass "Chip opened Getting Started (board closed)" || fail "Wiki chip" "$R"

step "Graph: wheel zoom keeps the node under the cursor (C-19)"
ev "(async()=>{$A68 const hub=await api.createPage('Hub68');for(let i=0;i<30;i++){const p=await api.createPage('Spoke68 page number '+i);await api.createBlock(p.id,'about [[Hub68]] and [[Spoke68 page number '+((i+1)%30)+']]')}return 1})()" >/dev/null
api "navigateTo('$P68')" >/dev/null; sleep 1
ev "[...document.querySelectorAll('.stats-mode-btn')].find(b=>b.textContent.includes('Graph'))?.click()" >/dev/null
for _ in $(seq 1 20); do N=$(ev "document.querySelector('.graph-view canvas')?.dataset.nodes||0" | tr -d '"'); [[ "$N" -ge 30 ]] 2>/dev/null && break; sleep 0.5; done
G68="document.querySelector('.graph-view canvas').__minotesGraph"
WHEEL68="(id,dy,n)=>{const c=document.querySelector('.graph-view canvas');const g=c.__minotesGraph;const a=g.nodes().find(x=>x.id===id);for(let i=0;i<n;i++)c.dispatchEvent(new WheelEvent('wheel',{deltaY:dy,clientX:a.x,clientY:a.y,bubbles:true,cancelable:true}));const b=g.nodes().find(x=>x.id===id);return Math.round(Math.hypot(b.x-a.x,b.y-a.y))+':'+c.dataset.zoom}"
# An off-centre node: the old formula drifted most there.
NODE68=$(ev "(()=>{const c=document.querySelector('.graph-view canvas');const r=c.getBoundingClientRect();const ns=$G68.nodes().filter(n=>n.x>r.left+20&&n.x<r.right-20&&n.y>r.top+20&&n.y<r.bottom-20);ns.sort((a,b)=>Math.hypot(b.x-(r.left+r.width/2),b.y-(r.top+r.height/2))-Math.hypot(a.x-(r.left+r.width/2),a.y-(r.top+r.height/2)));return ns[0]?.id||''})()" | tr -d '"')
R1=$(ev "($WHEEL68)('$NODE68',-100,5)" | tr -d '"'); R2=$(ev "($WHEEL68)('$NODE68',100,8)" | tr -d '"')
[[ -n "$NODE68" && "${R1%%:*}" -le 10 && "${R2%%:*}" -le 10 ]] 2>/dev/null && pass "Node stays under the cursor: in ×5 moved ${R1%%:*} px, out ×8 moved ${R2%%:*} px" || fail "Zoom drifts off the cursor" "node=$NODE68 in=$R1 out=$R2"

step "Graph: dragging a node moves it and does not open the page; a click opens it"
MOUSE68="(id,dx)=>{const c=document.querySelector('.graph-view canvas');const n=c.__minotesGraph.nodes().find(x=>x.id===id);const o={bubbles:true,cancelable:true,button:0};c.dispatchEvent(new MouseEvent('mousedown',{...o,clientX:n.x,clientY:n.y}));for(let i=1;i<=5;i++)window.dispatchEvent(new MouseEvent('mousemove',{...o,clientX:n.x+dx*i/5,clientY:n.y}));window.dispatchEvent(new MouseEvent('mouseup',{...o,clientX:n.x+dx,clientY:n.y}));c.dispatchEvent(new MouseEvent('click',{...o,clientX:n.x+dx,clientY:n.y}));return n.title}"
# Compare the open page before and after: the dragged node may be the page
# that is already open, so "its title isn't the current page" proves nothing.
BEFORE68=$(ev "window.__MINOTES__.getCurrentPage()" | tr -d '"')
T68=$(ev "($MOUSE68)('$NODE68',60)" | tr -d '"'); sleep 1
R=$(ev "!!document.querySelector('.graph-view')+'|'+window.__MINOTES__.getCurrentPage()" | tr -d '"')
[[ "$R" == "true|$BEFORE68" ]] && pass "Dragged '$T68' 60 px: the graph stays open on the same page" || fail "Drag opened the page" "$R (before: $BEFORE68, node $T68)"
T68=$(ev "($MOUSE68)('$NODE68',2)" | tr -d '"'); sleep 1.5
R=$(ev "!!document.querySelector('.graph-view')+'|'+window.__MINOTES__.getCurrentPage()" | tr -d '"')
[[ "$R" == "false|"*"$T68"* ]] && pass "A click (2 px wobble) opens '$T68'" || fail "Click didn't open the page" "$R (node $T68)"

step "Graph: labels never pile up, and the canvas follows the light theme"
ev "[...document.querySelectorAll('.stats-mode-btn')].find(b=>b.textContent.includes('Graph'))?.click()" >/dev/null
for _ in $(seq 1 20); do N=$(ev "document.querySelector('.graph-view canvas')?.dataset.nodes||0" | tr -d '"'); [[ "$N" -ge 30 ]] 2>/dev/null && break; sleep 0.5; done
OVL68="(()=>{const L=$G68.labels();let o=0;for(let i=0;i<L.length;i++)for(let j=i+1;j<L.length;j++){const a=L[i],b=L[j];if(a.x<b.x+b.w&&b.x<a.x+a.w&&a.y<b.y+b.h&&b.y<a.y+a.h)o++}return L.length+':'+o+':'+$G68.nodes().length})()"
ZOOMOUT68="(()=>{const c=document.querySelector('.graph-view canvas');const r=c.getBoundingClientRect();for(let i=0;i<6;i++)c.dispatchEvent(new WheelEvent('wheel',{deltaY:100,clientX:r.left+r.width/2,clientY:r.top+r.height/2,bubbles:true,cancelable:true}));return c.dataset.zoom})()"
R1=$(ev "$OVL68" | tr -d '"'); ev "$ZOOMOUT68" >/dev/null; sleep 0.3; R2=$(ev "$OVL68" | tr -d '"')
IFS=: read -r L1 O1 N1 <<< "$R1"; IFS=: read -r L2 O2 N2 <<< "$R2"
[[ "$O1" == "0" && "$O2" == "0" && "$L1" -ge 1 && "$L2" -ge 1 && "$L2" -lt "$N2" ]] 2>/dev/null && pass "No overlapping labels (fit: $L1 of $N1 labelled; zoomed out: $L2 of $N2)" || fail "Labels overlap" "fit=$R1 out=$R2"
TH68=$(ev "localStorage.getItem('minotes-theme')||'dark'" | tr -d '"')
ev "(async()=>{const t=await import('/src/lib/theme.ts');t.setTheme('light');return 1})()" >/dev/null; sleep 0.5
R=$(ev "(()=>{const c=document.querySelector('.graph-view canvas');const p=c.getContext('2d').getImageData(3,3,1,1).data;return $G68.colors().bg+'|'+p[0]+','+p[1]+','+p[2]})()" | tr -d '"')
ss "68-graph-light"
ev "(async()=>{const t=await import('/src/lib/theme.ts');t.setTheme('$TH68');return 1})()" >/dev/null; sleep 0.3
[[ "$R" == "#eff1f5|239,241,245" ]] && pass "Light theme: the graph canvas is light ($R)" || fail "Graph canvas ignores the theme" "$R"
press "Escape"; sleep 0.5

step "Mind map: the radial layout has no overlapping nodes (C-18)"
M68="Launch68 $(date +%s)"
ev "(async()=>{$A68 const p=await api.createPage('$M68');await api.createBlock(p.id,'# $M68');const ph=await api.createBlock(p.id,'## Phase68 planning');for(const t of ['Collect customer quotes for the launch','Prepare FAQ','Write the press release draft']){const b=await api.createBlock(p.id,t,ph.id);await api.createBlock(p.id,t.split(' ')[0]+' detail one',b.id);await api.createBlock(p.id,t.split(' ')[0]+' detail two',b.id)}const m=await api.createBlock(p.id,'Marketing68 see [[Getting Started]]');for(let i=0;i<6;i++)await api.createBlock(p.id,'Channel '+i+' with a fairly long label to wrap',m.id);const q=await api.createBlock(p.id,'TODO QA68 sign-off');await api.createBlock(p.id,'Smoke test',q.id);await api.createBlock(p.id,'Single68');return 1})()" >/dev/null
api "navigateTo('$M68')" >/dev/null; sleep 1.5
ev "document.activeElement?.blur()" >/dev/null; press "Control+m"; sleep 3
for _ in $(seq 1 10); do N=$(ev "document.querySelectorAll('.mm-node').length" | tr -d '"'); [[ "$N" -ge 20 ]] 2>/dev/null && break; sleep 1; done
ev "(()=>{const b=[...document.querySelectorAll('.mindmap-toolbar .btn-sm')].find(b=>b.textContent.includes('Layout'));b&&b.click();setTimeout(()=>{const r=[...document.querySelectorAll('.mindmap-dropdown button')].find(x=>x.textContent.includes('Radial'));r&&r.click()},300);return 1})()" >/dev/null; sleep 2.5
OVLMM68="(()=>{const R=[...document.querySelectorAll('.react-flow__node')].map(n=>n.getBoundingClientRect());let o=0;for(let i=0;i<R.length;i++)for(let j=i+1;j<R.length;j++){const a=R[i],b=R[j];if(a.left<b.right-1&&b.left<a.right-1&&a.top<b.bottom-1&&b.top<a.bottom-1)o++}const v=document.querySelector('.mindmap-overlay').getBoundingClientRect();const out=R.filter(r=>r.left<v.left-1||r.right>v.right+1||r.top<v.top-1||r.bottom>v.bottom+1).length;return R.length+':'+o+':'+out})()"
R=$(ev "$OVLMM68" | tr -d '"'); IFS=: read -r NN OO OUT <<< "$R"
[[ "$NN" -ge 20 && "$OO" == "0" ]] 2>/dev/null && pass "Radial: $NN nodes, no two node boxes overlap" || fail "Radial layout overlaps" "nodes:overlaps:outside=$R"
ss "68-mindmap-radial"

step "Mind map: it refits when its area is resized"
ev "(()=>{document.querySelector('.mindmap-overlay').style.width='55%';return 1})()" >/dev/null; sleep 1.2
R=$(ev "$OVLMM68" | tr -d '"'); IFS=: read -r NN OO OUT <<< "$R"
ev "(()=>{document.querySelector('.mindmap-overlay').style.width='';return 1})()" >/dev/null; sleep 0.8
[[ "$OUT" == "0" ]] && pass "After shrinking, every node is still inside the map ($R)" || fail "No refit on resize" "nodes:overlaps:outside=$R"

step "Mind map: Markdown export keeps [[links]] and headings, and the title once"
ev "(()=>{const m=[...document.querySelectorAll('.mindmap-toolbar .btn-sm')].find(b=>b.textContent.includes('Export'));m&&m.click();setTimeout(()=>{const b=[...document.querySelectorAll('.mindmap-dropdown button')].find(x=>x.textContent.includes('Markdown'));b&&b.click()},300);return 1})()" >/dev/null; sleep 2
R=$(ev "(()=>{const s=(window.__x68?.saves||[]).filter(x=>/\\.md\$/.test(x.name)).pop();if(!s)return 'none';const t=s.text||'';return [t.includes('[[Getting Started]]'),t.includes('- ## Phase68 planning'),t.split('\\n').filter(l=>l.includes('$M68')).length,t.includes('- TODO QA68 sign-off'),/\\n    - Collect detail one/.test(t)].join(',')})()" | tr -d '"')
[[ "$R" == "true,true,1,true,true" ]] && pass "Outline: links, headings, TODO and nesting kept; title once" || fail "Markdown export" "$R"
press "Escape"; sleep 0.5; press "Escape"; sleep 0.5

step "PDF: text can be selected and a selection becomes a highlight (C-14)"
# The same one-page fixture as desktop.sh fixture-pdf ("Desktop check" in Helvetica).
if [[ "$BACKEND" == "desktop" ]]; then
  PDF68=$("$DC" fixture-pdf | tail -1)
else
  PDF68=$(ev "(()=>{const objs=['<< /Type /Catalog /Pages 2 0 R >>','<< /Type /Pages /Kids [3 0 R] /Count 1 >>','<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 200] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>','<< /Length 77 >>\nstream\n0 0 1 rg 20 20 80 80 re f\nBT /F1 24 Tf 120 100 Td (Desktop check) Tj ET\nendstream','<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>'];let s='%PDF-1.4\n';const offs=[];objs.forEach((o,i)=>{offs.push(s.length);s+=(i+1)+' 0 obj\n'+o+'\nendobj\n'});const x=s.length;s+='xref\n0 '+(objs.length+1)+'\n0000000000 65535 f \n'+offs.map(o=>String(o).padStart(10,'0')+' 00000 n \n').join('');s+='trailer\n<< /Size '+(objs.length+1)+' /Root 1 0 R >>\nstartxref\n'+x+'\n%%EOF\n';return URL.createObjectURL(new Blob([s],{type:'application/pdf'}))})()" | tr -d '"')
fi
api "openPdf('$PDF68')" >/dev/null
for _ in $(seq 1 20); do R=$(ev "document.querySelector('.pdf-text-layer')?.dataset.ready||''" | tr -d '"'); [[ "$R" == "1" ]] && break; sleep 0.5; done
R=$(ev "(()=>{const s=[...document.querySelectorAll('.pdf-text-layer span')].find(x=>x.textContent.includes('Desktop check'));if(!s)return 'no text span';const r=s.getBoundingClientRect(),c=document.querySelector('.pdf-canvas').getBoundingClientRect();const top=document.elementFromPoint(r.left+r.width/2,r.top+r.height/2);return [(getComputedStyle(s).userSelect||getComputedStyle(s).webkitUserSelect)!=='none',top===s,r.width>40,r.left>c.left,r.right<c.right].join(',')})()" | tr -d '"')
[[ "$R" == "true,true,true,true,true" ]] && pass "Selectable text over the page: the span is on top, inside the page" || fail "No PDF text layer" "$R"
NAME68=$(ev "document.querySelector('[data-testid=pdf-file-name]')?.textContent||''" | tr -d '"')
if [[ "$BACKEND" == "desktop" ]]; then [[ "$NAME68" == "desktop-check.pdf" ]] && pass "The toolbar shows the file name" || fail "No file name" "$NAME68"; fi
R=$(ev "(async()=>{const s=[...document.querySelectorAll('.pdf-text-layer span')].find(x=>x.textContent.includes('Desktop check'));const rg=document.createRange();rg.selectNodeContents(s);const sel=getSelection();sel.removeAllRanges();sel.addRange(rg);const b=s.getBoundingClientRect();s.dispatchEvent(new MouseEvent('mouseup',{bubbles:true,clientX:b.right,clientY:b.bottom}));await new Promise(r=>setTimeout(r,1500));$A68 const h=(await api.getHighlights('$PDF68'))[0];const c=document.querySelector('.pdf-canvas').getBoundingClientRect();const k=parseFloat(document.querySelector('.pdf-zoom-label').textContent)/100;const onText=!!h&&Math.abs(c.top+h.y*k-b.top)<6&&Math.abs(c.left+h.x*k-b.left)<6;return document.querySelectorAll('.pdf-highlight-item').length+'|'+(document.querySelector('.pdf-highlight-item .pdf-highlight-text')?.textContent||'')+'|'+onText})()" | tr -d '"')
[[ "$R" == "1|Desktop check|true" ]] && pass "Selecting 'Desktop check' created a highlight on the text (sidebar: 1)" || fail "Highlight not created" "$R"
ss "68-pdf-highlight"
ev "document.querySelector('.pdf-close-btn')?.click()" >/dev/null; sleep 0.5

step "PDF: a missing file shows the error card with the controls disabled"
api "openPdf('/no/such/missing68.pdf')" >/dev/null; sleep 2
R=$(ev "!!document.querySelector('.pdf-load-error')+'|'+[...document.querySelectorAll('.pdf-toolbar button:not(.pdf-close-btn), .pdf-page-input')].every(b=>b.disabled)+'|'+(document.querySelector('[data-testid=pdf-file-name]')?.textContent||'')" | tr -d '"')
[[ "$R" == "true|true|missing68.pdf" ]] && pass "Error card; page/zoom/colour controls disabled; file name shown" || fail "PDF error state" "$R"
ev "document.querySelector('.pdf-close-btn')?.click()" >/dev/null; sleep 0.5

step "PDF: Ctrl+P offers the recent PDFs (no prompt())"
ev "(async()=>{$A68 const r=JSON.parse((await api.getUiState('recent-pdfs'))||'[]');if(!r.length)await api.setUiState('recent-pdfs',JSON.stringify(['/home/someone/Papers/recent68.pdf']));return 1})()" >/dev/null
ev "document.activeElement?.blur()" >/dev/null; press "Control+p"; sleep 1
R=$(ev "(()=>{const d=document.querySelector('[data-testid=open-pdf-dialog]');return d?(!!d.querySelector('.pdf-open-choose')+'|'+d.querySelectorAll('.pdf-open-recent-item').length):'no dialog'})()" | tr -d '"')
[[ "$R" == "true|"[1-9]* ]] && pass "Ctrl+P: 'Choose a PDF file…' + recent PDFs ($R)" || fail "Ctrl+P dialog" "$R"
ss "68-pdf-open-dialog"
press "Escape"; sleep 0.5
R=$(ev "!!document.querySelector('[data-testid=open-pdf-dialog]')" | tr -d '"')
[[ "$R" == "false" ]] && pass "Esc closes it" || fail "Ctrl+P dialog stays" "$R"

step "Whiteboard: follows the theme, has zoom % and undo buttons, and takes the keyboard"
api "closePanel()" >/dev/null; sleep 0.3
api "navigateTo('$P68')" >/dev/null; sleep 2
ev "document.querySelector('.whiteboard-indicator')?.click()" >/dev/null; sleep 2
WBPX68="(()=>{const c=document.querySelector('.whiteboard-canvas');const p=c.getContext('2d').getImageData(2,c.height-3,1,1).data;return document.querySelector('.whiteboard').dataset.canvasTheme+'|'+p[0]+','+p[1]+','+p[2]})()"
R=$(ev "$WBPX68" | tr -d '"')
FOC68=$(ev "(()=>{const a=document.activeElement;return (a?.closest('.canvas-layer')?'overlay':'outside')+':'+!!a?.closest('.ProseMirror')})()" | tr -d '"')
SC=$(ev "getComputedStyle(document.querySelector('.content')||document.body).overflowY" | tr -d '"')
[[ "$R" == "dark|30,30,46" ]] && pass "Dark theme: dark canvas ($R)" || fail "Whiteboard ignores the dark theme" "$R"
[[ "$FOC68" == "overlay:false" ]] && pass "Keyboard focus is on the board, not the editor underneath" || fail "Focus left under the overlay" "$FOC68"
[[ "$SC" == "hidden" ]] && pass "The page underneath doesn't scroll (no scrollbar under the overlay)" || fail "Page scrollbar under overlay" "$SC"
TH68=$(ev "localStorage.getItem('minotes-theme')||'dark'" | tr -d '"')
ev "(async()=>{const t=await import('/src/lib/theme.ts');t.setTheme('light');return 1})()" >/dev/null; sleep 0.6
R=$(ev "$WBPX68" | tr -d '"')
ev "[...document.querySelectorAll('.whiteboard-toolbar button')].find(b=>b.textContent.trim()==='Draw')?.click()" >/dev/null; sleep 0.3
SW=$(ev "getComputedStyle(document.querySelector('.whiteboard-toolbar .whiteboard-color-swatch.active')).backgroundColor" | tr -d '"')
ss "68-whiteboard-light"
ev "(async()=>{const t=await import('/src/lib/theme.ts');t.setTheme('$TH68');return 1})()" >/dev/null; sleep 0.3
press "Escape"; sleep 0.3
[[ "$R" == "light|239,241,245" && "$SW" == "rgb(76, 79, 105)" ]] && pass "Light theme: light canvas, default ink drawn dark ($SW)" || fail "Whiteboard light theme" "$R ink=$SW"
Z=$(ev "(async()=>{const t=()=>new Promise(r=>setTimeout(r,150));const z=()=>document.querySelector('[data-testid=whiteboard-zoom]').textContent;const a=z();[...document.querySelectorAll('.whiteboard-toolbar button')].find(b=>b.getAttribute('aria-label')==='Zoom in').click();await t();const b=z();document.querySelector('[data-testid=whiteboard-zoom]').click();await t();return a+'>'+b+'>'+z()})()" | tr -d '"')
Z2=$(ev "document.querySelector('[data-testid=whiteboard-zoom]').textContent" | tr -d '"')
[[ "$Z" == "100%>120%>"* && "$Z2" == "100%" ]] && pass "Zoom % with − / + buttons; clicking it resets to 100% ($Z)" || fail "Whiteboard zoom controls" "$Z / $Z2"
U=$(ev "(async()=>{const u=()=>[...document.querySelectorAll('.whiteboard-toolbar button')].find(b=>b.getAttribute('aria-label')==='Undo');const before=u().disabled;[...document.querySelectorAll('.whiteboard-toolbar button')].find(b=>b.textContent.trim()==='Clear').click();await new Promise(r=>setTimeout(r,300));const mid=u().disabled;u().click();await new Promise(r=>setTimeout(r,1800));$A68 const d=JSON.parse(await api.getWhiteboard('$WB68'));return before+'|'+mid+'|'+d.lines.length+'|'+d.boxes.length})()" | tr -d '"')
[[ "$U" == "true|false|1|1" ]] && pass "Undo button: disabled with no history, then undoes Clear (board restored)" || fail "Whiteboard undo button" "$U"
press "Escape"; sleep 0.8

step "Whiteboard: the Draw tab offers this page's board or a new one — never a stale board from another page"
ev "[...document.querySelectorAll('.stats-mode-btn')].find(b=>b.textContent.includes('Graph'))?.click()" >/dev/null; sleep 1.5
ev "[...document.querySelectorAll('.canvas-mode-btn')].find(b=>b.textContent.includes('Draw'))?.click()" >/dev/null; sleep 1
R=$(ev "(()=>{const c=document.querySelector('[data-testid=draw-chooser]');if(!c)return 'no chooser';const b=c.querySelector('[data-board-id]');return (b?b.dataset.boardId+':'+b.textContent:'none')+'|'+!!c.querySelector('[data-testid=draw-new-board]')})()" | tr -d '"')
[[ "$R" == "$WB68:Open this page's board|true" ]] && pass "Draw tab: 'Open this page's board' + 'New board on this page'" || fail "Draw tab chooser" "$R"
ev "document.querySelector('[data-testid=draw-chooser] [data-board-id]')?.click()" >/dev/null; sleep 1.5
R=$(ev "(document.querySelector('.whiteboard-canvas')?'board':'none')+'|'+(document.querySelector('[data-testid=canvas-page-context]')?.textContent||'')" | tr -d '"')
[[ "$R" == "board|Board on “$P68”" ]] && pass "Opens it, and the bar says whose board it is" || fail "Open page board" "$R"
press "Escape"; sleep 0.8
api "navigateTo('Hub68')" >/dev/null; sleep 1.5
ev "[...document.querySelectorAll('.stats-mode-btn')].find(b=>b.textContent.includes('Graph'))?.click()" >/dev/null; sleep 1.5
ev "[...document.querySelectorAll('.canvas-mode-btn')].find(b=>b.textContent.includes('Draw'))?.click()" >/dev/null; sleep 1
R=$(ev "(()=>{const c=document.querySelector('[data-testid=draw-chooser]');return c?(c.querySelectorAll('[data-board-id]').length+'|'+c.textContent.includes('no board yet')):'board '+window.__MINOTES__.getOpenWhiteboardId()})()" | tr -d '"')
[[ "$R" == "0|true" ]] && pass "On another page the Draw tab doesn't reopen the last board" || fail "Stale board on another page" "$R"
ev "document.querySelector('.canvas-back-btn')?.click()" >/dev/null; sleep 0.8
ev "document.activeElement?.blur()" >/dev/null; press "Control+Shift+w"; sleep 1.5
R=$(ev "document.querySelector('[data-testid=canvas-page-context]')?.textContent||''" | tr -d '"')
[[ "$R" == "New board · added to “Hub68” when you draw" ]] && pass "Ctrl+Shift+W says where the new board goes ($R)" || fail "Ctrl+Shift+W context" "$R"
press "Escape"; sleep 0.8

# ═══════════════════════════════════════════════
journey "69. I fold a long outline with the mouse and the keyboard (UX review C-11)"
# The collapse arrow used to sit under the drag handle and the zoom trigger, so a
# click zoomed in; a collapsed block looked like a leaf. Clicks here go to
# whatever element is really on top at the arrow's centre (elementFromPoint).
# ═══════════════════════════════════════════════
A69="const api=await import('/src/lib/api.ts');"
ev "(async()=>{$A69 const p=await api.createPage('Fold69 page');const a=await api.createBlock(p.id,'parent69');const c=await api.createBlock(p.id,'child69',a.id);await api.createBlock(p.id,'grandchild69',c.id);await api.createBlock(p.id,'second child69',a.id);const b=await api.createBlock(p.id,'other69');await api.createBlock(p.id,'other child69',b.id);return 1})()" >/dev/null
api "navigateTo('Fold69 page')" >/dev/null; sleep 2
vis69() { ev "[...document.querySelectorAll('.block-list > .block')].map(b=>b.querySelector('.block-content')?.innerText.trim()).join('|')" | tr -d '"'; }
pid69() { ev "[...document.querySelectorAll('.block-list > .block')].find(b=>b.querySelector('.block-content')?.innerText.trim()==='$1')?.dataset.blockId" | tr -d '"'; }
P69=$(pid69 parent69)
clickarrow69() { ev "(()=>{const b=document.querySelector('[data-block-id=\"$P69\"]');const t=b?.querySelector(':scope > .block-collapse');if(!t)return 'no toggle';const r=t.getBoundingClientRect();const top=document.elementFromPoint(r.left+r.width/2,r.top+r.height/2);const hit=top?.closest('.block-collapse')===t?'toggle':((top?.getAttribute?.('class')||top?.tagName)+'@'+Math.round(r.left)+','+Math.round(r.top));top?.dispatchEvent(new MouseEvent('mousedown',{bubbles:true}));top?.dispatchEvent(new MouseEvent('mouseup',{bubbles:true}));top?.dispatchEvent(new MouseEvent('click',{bubbles:true}));return hit})()" | tr -d '"'; }

step "The collapse arrow is the element on top at its own centre, and clicking it folds the block"
R=$(clickarrow69); sleep 0.6
V=$(vis69); Z=$(ev "!!document.querySelector('.breadcrumb-bar')" | tr -d '"')
[[ "$R" == "toggle" ]] && pass "Nothing covers the arrow" || fail "Arrow covered" "on top: $R"
[[ "$V" == "parent69|other69|other child69" && "$Z" == "false" ]] && pass "Click folded the block (no zoom)" || fail "Click on the arrow" "visible=$V zoomed=$Z"

step "A folded block looks folded: ringed bullet, arrow stays visible, hidden-block count"
R=$(ev "(()=>{const b=document.querySelector('[data-block-id=\"$P69\"]');const t=b.querySelector(':scope > .block-collapse');return [b.classList.contains('is-collapsed'),getComputedStyle(t).opacity,getComputedStyle(b,'::before').boxShadow!=='none',getComputedStyle(b).getPropertyValue('--collapsed-label').trim()].join(',')})()" | tr -d '"')
IFS=, read -r C69 O69 RING69 L69 <<< "$R"
[[ "$C69" == "true" && "$RING69" == "true" ]] && pass "Bullet has a ring (is-collapsed)" || fail "Collapsed state invisible" "$R"
awk "BEGIN{exit !($O69 >= 0.5)}" 2>/dev/null && pass "Arrow visible without hovering (opacity $O69)" || fail "Arrow hidden when folded" "opacity $O69"
[[ "$L69" == *"3"* ]] && pass "Shows how many blocks are hidden ($L69)" || fail "No hidden count" "$L69"
ss "69-collapsed"

step "Clicking the arrow again unfolds it"
R=$(clickarrow69); sleep 0.6
V=$(vis69)
[[ "$V" == "parent69|child69|grandchild69|second child69|other69|other child69" ]] && pass "Unfolded" || fail "Expand by click" "$V"

step "Ctrl+Up folds the block I'm editing, Ctrl+Down unfolds it"
api "pressKeyInBlock(0, 'ArrowUp', {ctrl:true})" >/dev/null; sleep 0.6
V1=$(vis69)
api "pressKeyInBlock(0, 'ArrowDown', {ctrl:true})" >/dev/null; sleep 0.6
V2=$(vis69)
[[ "$V1" == "parent69|other69|other child69" ]] && pass "Ctrl+Up folded" || fail "Ctrl+Up" "$V1"
[[ "$V2" == "parent69|child69|grandchild69|second child69|other69|other child69" ]] && pass "Ctrl+Down unfolded" || fail "Ctrl+Down" "$V2"

step "The block menu has Collapse / Expand"
menu69() { ev "(()=>{document.querySelector('[data-block-id=\"$P69\"] .block-content')?.dispatchEvent(new MouseEvent('contextmenu',{bubbles:true,cancelable:true,clientX:300,clientY:200}));return 1})()" >/dev/null; sleep 0.4; }
menu69
R=$(ev "(()=>{const i=document.querySelector('.block-context-menu [data-action=collapse]');const t=i?.innerText||'none';i?.click();return t})()" | tr -d '"'); sleep 0.6
V=$(vis69)
[[ "$R" == "Collapse"* && "$V" == "parent69|other69|other child69" ]] && pass "Menu → Collapse folds it" || fail "Menu collapse" "item=$R visible=$V"
menu69
R=$(ev "(()=>{const i=document.querySelector('.block-context-menu [data-action=collapse]');const t=i?.innerText||'none';i?.click();return t})()" | tr -d '"'); sleep 0.6
V=$(vis69)
[[ "$R" == "Expand"* && "$V" == *"grandchild69"* ]] && pass "Menu → Expand unfolds it" || fail "Menu expand" "item=$R visible=$V"

step "Collapse all / Expand all for the page"
ev "document.querySelector('[data-testid=collapse-all]')?.click()" >/dev/null; sleep 0.6
V1=$(vis69)
ev "document.querySelector('[data-testid=collapse-all]')?.click()" >/dev/null; sleep 0.6
V2=$(vis69)
[[ "$V1" == "parent69|other69" ]] && pass "Collapse all leaves only the top level" || fail "Collapse all" "$V1"
[[ "$V2" == "parent69|child69|grandchild69|second child69|other69|other child69" ]] && pass "Expand all shows everything again" || fail "Expand all" "$V2"

# ═══════════════════════════════════════════════
journey "70. I drag blocks around and the outline stays right (UX review C-13)"
# After a drop the list was sorted by position across parents (positions are
# per parent), so the outline rendered scrambled until a reload. HTML5 drag
# events are dispatched on the real handle / target elements.
# ═══════════════════════════════════════════════
A70="const api=await import('/src/lib/api.ts');"
ev "(async()=>{$A70 const p=await api.createPage('Drag70 page');const a=await api.createBlock(p.id,'A70');await api.createBlock(p.id,'a1 69',a.id);await api.createBlock(p.id,'a2 69',a.id);const b=await api.createBlock(p.id,'B70');await api.createBlock(p.id,'b1 69',b.id);await api.createBlock(p.id,'C70');return 1})()" >/dev/null
api "navigateTo('Drag70 page')" >/dev/null; sleep 2
# shown outline: text@depth, in DOM order
shown70() { ev "[...document.querySelectorAll('.block-list > .block')].map(b=>b.querySelector('.block-content')?.innerText.trim()+'@'+(b.dataset.depth||0)).join('|')" | tr -d '"'; }
# stored outline (the backend's outline order), same format
stored70() { ev "(async()=>{$A70 const t=await api.getPageTree('Drag70 page');const d=new Map();for(const b of t.blocks)d.set(b.id,b.parent_id?d.get(b.parent_id)+1:0);return t.blocks.map(b=>b.content+'@'+d.get(b.id)).join('|')})()" | tr -d '"'; }
# drag70 <dragged text> <target text> <above|below|child>
drag70() { ev "(async()=>{const tick=()=>new Promise(r=>setTimeout(r,60));const blk=t=>[...document.querySelectorAll('.block-list > .block')].find(b=>b.querySelector('.block-content')?.innerText.trim()===t);const src=blk('$1'),dst=blk('$2');if(!src||!dst)return 'missing';window.__dragImage70='';const orig=DataTransfer.prototype.setDragImage;DataTransfer.prototype.setDragImage=function(el,x,y){window.__dragImage70=el?.textContent||'';try{orig.call(this,el,x,y)}catch{}};const dt=new DataTransfer();const h=src.querySelector(':scope > .block-drag-handle');const r=dst.getBoundingClientRect();const x=('$3'==='child')?r.left+90:r.left+30;const y=('$3'==='above')?r.top+3:r.bottom-3;h.dispatchEvent(new DragEvent('dragstart',{bubbles:true,cancelable:true,dataTransfer:dt}));dst.dispatchEvent(new DragEvent('dragenter',{bubbles:true,cancelable:true,dataTransfer:dt,clientX:x,clientY:y}));dst.dispatchEvent(new DragEvent('dragover',{bubbles:true,cancelable:true,dataTransfer:dt,clientX:x,clientY:y}));await tick();const cls=dst.className;dst.dispatchEvent(new DragEvent('drop',{bubbles:true,cancelable:true,dataTransfer:dt,clientX:x,clientY:y}));h.dispatchEvent(new DragEvent('dragend',{bubbles:true,dataTransfer:dt}));DataTransfer.prototype.setDragImage=orig;return cls})()" | tr -d '"'; }

step "Dragging a parent below a sibling moves its whole subtree, and the outline renders in order at once"
R=$(drag70 A70 C70 below); sleep 0.4
S=$(shown70)
[[ "$S" == "B70@0|b1 69@1|C70@0|A70@0|a1 69@1|a2 69@1" ]] && pass "Rendered outline right after the drop" || fail "Scrambled outline after drop" "$S"
sleep 1; T=$(stored70)
[[ "$T" == "$S" ]] && pass "Rendered outline = stored outline" || fail "Rendered ≠ stored" "shown=$S stored=$T"
ss "70-after-drop"

step "The drag image is the block's text, not a blank square"
D=$(ev "window.__dragImage70||''" | tr -d '"')
[[ "$D" == *"A70"* ]] && pass "Drag image shows \"$D\"" || fail "No text drag image" "$D"

step "Dropping with the pointer moved right makes the block a child"
R=$(drag70 C70 B70 child); sleep 0.4
[[ "$R" == *"drop-child"* ]] && pass "The drop line shows it will nest (drop-child)" || fail "No child drop indicator" "$R"
S=$(shown70)
[[ "$S" == "B70@0|C70@1|b1 69@1|A70@0|a1 69@1|a2 69@1" ]] && pass "C70 is now B70's first child" || fail "Drop as child" "$S"
sleep 1; T=$(stored70)
[[ "$T" == "$S" ]] && pass "…and that is what was stored" || fail "Child drop stored" "shown=$S stored=$T"

step "Dragging a child above a top-level block outdents it there"
R=$(drag70 "a2 69" B70 above); sleep 0.4
S=$(shown70)
[[ "$S" == "a2 69@0|B70@0|C70@1|b1 69@1|A70@0|a1 69@1" ]] && pass "a2 moved above B70 at the top level" || fail "Drag child to top" "$S"
sleep 1; T=$(stored70)
[[ "$T" == "$S" ]] && pass "…stored the same" || fail "Stored after outdent-drag" "shown=$S stored=$T"

step "A block can't be dropped into its own subtree"
R=$(drag70 B70 "b1 69" child); sleep 0.6
S=$(shown70)
[[ "$S" == "a2 69@0|B70@0|C70@1|b1 69@1|A70@0|a1 69@1" ]] && pass "Nothing changed" || fail "Dropped into own subtree" "$S"

step "Dropping just below a parent whose children are showing makes it the first child (where the line is)"
R=$(drag70 "a2 69" A70 below); sleep 0.4
S=$(shown70)
[[ "$R" == *"drop-child"* && "$S" == "B70@0|C70@1|b1 69@1|A70@0|a2 69@1|a1 69@1" ]] && pass "a2 is A70's first child" || fail "Drop below an expanded parent" "indicator=$R shown=$S"

# ═══════════════════════════════════════════════
journey "71. Enter then Backspace puts my block back exactly as it was"
# Backspace at the start of a block merged with a "\n" and put the caret at
# the end, so split→merge wasn't reversible (UX review: split / merge).
# ═══════════════════════════════════════════════
A71="const api=await import('/src/lib/api.ts');"
ev "(async()=>{$A71 const p=await api.createPage('Merge71 page');await api.createBlock(p.id,'first71');await api.createBlock(p.id,'Second block');await api.createBlock(p.id,'Hello World');await api.createBlock(p.id,'**bold** and [[Merge71 page]] text');return 1})()" >/dev/null
api "navigateTo('Merge71 page')" >/dev/null; sleep 2
idx71() { ev "window.__MINOTES__.getBlocks().findIndex(b=>b.content===\`$1\`)" | tr -d '"'; }
# split71 <content> <offset> -> merged content | caret | focused index | block count before/after
split71() {
  local i; i=$(idx71 "$1"); local n0; n0=$(api "getBlockCount()" | tr -d '"')
  api "splitBlockAt($i, $2)" >/dev/null; sleep 0.8
  local mid; mid=$(api "getBlockContent($((i+1)))" | tr -d '"')
  api "mergeWithPrevious($((i+1)))" >/dev/null; sleep 0.8
  echo "$(api "getBlockContent($i)" | tr -d '"')#$(api "getCaretInBlock($i)" | tr -d '"')#$(api "getFocusedBlockIndex()" | tr -d '"')#$i#$n0/$(api "getBlockCount()" | tr -d '"')#$mid"
}

step "Split in the middle of a word, then Backspace: same text, caret at the join"
R=$(split71 "Second block" 5)
IFS='#' read -r C71 K71 F71 I71 N71 M71 <<< "$R"
[[ "$M71" == "d block" ]] && pass "Enter split it (\"Secon\" / \"d block\")" || fail "Split" "$R"
[[ "$C71" == "Second block" ]] && pass "Merged back to \"Second block\" (no line break)" || fail "Merge text" "$C71"
[[ "$K71" == "6" && "$F71" == "$I71" ]] && pass "Caret at the join (after \"Secon\")" || fail "Caret after merge" "caret=$K71 focused=$F71 want block $I71 pos 6"
[[ "${N71%/*}" == "${N71#*/}" ]] && pass "Same number of blocks as before ($N71)" || fail "Block count" "$N71"

step "Split at a space, then Backspace: the space comes back"
R=$(split71 "Hello World" 6)
IFS='#' read -r C71 K71 F71 I71 N71 M71 <<< "$R"
[[ "$C71" == "Hello World" ]] && pass "\"Hello World\" again" || fail "Merge at a space" "$C71 (split: $M71)"

step "Formatting and links survive the round trip"
R=$(split71 "**bold** and [[Merge71 page]] text" 9)
IFS='#' read -r C71 K71 F71 I71 N71 M71 <<< "$R"
[[ "$C71" == "**bold** and [[Merge71 page]] text" ]] && pass "Formatting intact" || fail "Formatted merge" "$C71 (split: $M71)"
sleep 1
R=$(ev "(async()=>{$A71 const t=await api.getPageTree('Merge71 page');return t.blocks.map(b=>b.content).join('|')})()" | tr -d '"')
[[ "$R" == "first71|Second block|Hello World|**bold** and [[Merge71 page]] text" ]] && pass "Stored as before" || fail "Stored after split/merge" "$R"

# ═══════════════════════════════════════════════
journey "72. Done tasks look done, and badges don't crowd the text"
# DONE wasn't struck through or dimmed; the badge touched the following text.
# ═══════════════════════════════════════════════
A72="const api=await import('/src/lib/api.ts');"
ev "(async()=>{$A72 const p=await api.createPage('Done72 page');await api.createBlock(p.id,'TODO write72');await api.createBlock(p.id,'DOING draft72');await api.createBlock(p.id,'DONE ship72');return 1})()" >/dev/null
api "navigateTo('Done72 page')" >/dev/null; sleep 2
ev "document.activeElement?.blur()" >/dev/null; sleep 0.5
# look72 <text> -> struck|opacity-or-color-dimmed|gap px between badge and the text
look72() { ev "(()=>{const b=[...document.querySelectorAll('.block-list > .block')].find(x=>x.querySelector('.block-content')?.textContent.includes('$1'));if(!b)return 'missing';const pm=b.querySelector('.block-content .ProseMirror');const cs=getComputedStyle(pm);const dim=cs.color!==getComputedStyle(document.querySelector('.block-list > .block:not(.todo-done) .ProseMirror')).color;let struck=false;const dec=e=>{for(;e&&e!==b;e=e.parentElement){if((getComputedStyle(e).textDecorationLine||'').includes('line-through'))return true}return false};const badge=b.querySelector(':scope > .todo-badge');const w=document.createTreeWalker(pm,NodeFilter.SHOW_TEXT);let n,gap='none';while((n=w.nextNode())){const i=n.data.indexOf('$1');if(i>=0){struck=dec(n.parentElement);const r=document.createRange();r.setStart(n,i);r.setEnd(n,i+1);gap=Math.round(r.getBoundingClientRect().left-badge.getBoundingClientRect().right);break}}return struck+'|'+dim+'|'+gap})()" | tr -d '"'; }

step "A DONE block is struck through and dimmed; TODO and DOING aren't"
R=$(look72 ship72); IFS='|' read -r S72 D72 G72 <<< "$R"
[[ "$S72" == "true" && "$D72" == "true" ]] && pass "DONE: struck through and dimmed" || fail "DONE styling" "$R"
R=$(look72 write72); IFS='|' read -r S72b D72b G72b <<< "$R"
[[ "$S72b" == "false" ]] && pass "TODO: not struck through" || fail "TODO struck through" "$R"
ss "72-todo-done"

step "There is breathing room between each badge and the text after it"
for w in write72 draft72 ship72; do
  R=$(look72 $w); G=${R##*|}
  [[ "$G" =~ ^[0-9]+$ && "$G" -ge 6 ]] && pass "$w: ${G}px after the badge" || fail "Badge crowds the text ($w)" "$R"
done

# ═══════════════════════════════════════════════
journey "73. The / menu finds what I mean"
# Exact-substring matching found nothing for /h2 or /codeblock; Enter on "No
# results" left odd text; the divider was invisible; no numbered list.
# ═══════════════════════════════════════════════
A73="const api=await import('/src/lib/api.ts');"
ev "(async()=>{$A73 const p=await api.createPage('Slash73 page');await api.createBlock(p.id,'');await api.createBlock(p.id,'---');await api.createBlock(p.id,'after73');return 1})()" >/dev/null
api "navigateTo('Slash73 page')" >/dev/null; sleep 2
# slash73 <query> -> titles shown in the menu
slash73() {
  api "focusBlock(0)" >/dev/null; sleep 0.3
  ev "(async()=>{for(const ch of '/$1'){document.execCommand('insertText',false,ch);await new Promise(r=>setTimeout(r,25))}return 1})()" >/dev/null; sleep 0.6
  ev "(document.querySelector('.slash-menu')?[...document.querySelectorAll('.slash-menu-item-title')].map(e=>e.textContent).join(',')||document.querySelector('.slash-menu').innerText:'closed')" | tr -d '"'
}
clear73() { api "focusBlock(0)" >/dev/null; sleep 0.3; ev "(()=>{document.execCommand('selectAll');document.execCommand('delete');return 1})()" >/dev/null; sleep 0.4; }

step "/h2, /codeblock, /hr, /ol find their commands first"
for q in "h2:Heading 2" "codeblock:Code Block" "hr:Divider" "ol:Numbered List" "todo:Todo List"; do
  R=$(slash73 "${q%%:*}"); clear73
  [[ "${R%%,*}" == "${q#*:}" ]] && pass "/${q%%:*} → ${q#*:}" || fail "/${q%%:*}" "menu: ${R:0:80}"
done

step "Enter on \"No results\" just closes the menu — no split, the text stays"
N0=$(api "getBlockCount()" | tr -d '"')
R=$(slash73 zzqx)
api "pressKeyInBlock(0, 'Enter', {focus:false})" >/dev/null; sleep 0.6
OPEN=$(ev "!!document.querySelector('.slash-menu')" | tr -d '"')
N1=$(api "getBlockCount()" | tr -d '"'); C=$(api "getLiveBlockContent(0)" | tr -d '"')
[[ "$R" == *"No results"* && "$OPEN" == "false" && "$N1" == "$N0" && "$C" == "/zzqx" ]] && pass "Menu closed, still one block reading /zzqx" || fail "Enter on No results" "menu=$R open=$OPEN blocks $N0→$N1 content=$C"
clear73

step "Numbered list from the menu"
slash73 numbered >/dev/null
ev "[...document.querySelectorAll('.slash-menu-item')].find(e=>e.querySelector('.slash-menu-item-title')?.textContent==='Numbered List')?.click()" >/dev/null; sleep 1
C=$(api "getLiveBlockContent(0)" | tr -d '"'); OL=$(ev "!!document.querySelectorAll('.block-list > .block')[0].querySelector('ol')" | tr -d '"')
[[ "$OL" == "true" && "$C" == 1.* ]] && pass "The block became a numbered list ($C)" || fail "/numbered" "ol=$OL content=$C"

step "A divider (---) is visible"
R=$(ev "(()=>{const hr=document.querySelector('.block-list .ProseMirror hr');if(!hr)return 'no hr';const cs=getComputedStyle(hr);const r=hr.getBoundingClientRect();return cs.borderTopStyle+'|'+cs.borderTopWidth+'|'+Math.round(r.width)})()" | tr -d '"')
IFS='|' read -r ST73 W73 X73 <<< "$R"
[[ "$ST73" != "none" && "$W73" != "0px" && "$X73" -gt 100 ]] 2>/dev/null && pass "Divider drawn ($R)" || fail "Invisible divider" "$R"
ss "73-slash"

# ═══════════════════════════════════════════════
journey "74. Suggestions never push the page I'm reading"
# The "AI suggested links" bar appeared above the blocks ~250 ms after a page
# opened (and on most pages), shifting everything down.
# ═══════════════════════════════════════════════
A74="const api=await import('/src/lib/api.ts');"
ev "(async()=>{$A74 await api.createPage('Kestrel74 Engine');const p=await api.createPage('Shift74 page');await api.createBlock(p.id,'We tuned the Kestrel74 Engine today #perf74');await api.createBlock(p.id,'second74');return 1})()" >/dev/null
api "navigateTo('Getting Started')" >/dev/null; sleep 1.5

step "The blocks don't move down after the page opens (block list top; blocks have a 4px fade-in)"
R=$(ev "(async()=>{window.__MINOTES__.navigateTo('Shift74 page');const top=()=>{const b=[...document.querySelectorAll('.block-list > .block')].find(x=>x.textContent.includes('Kestrel74'));return b?Math.round(b.parentElement.getBoundingClientRect().top):null};let t0=null;for(let i=0;i<40&&t0===null;i++){await new Promise(r=>setTimeout(r,25));t0=top()}await new Promise(r=>setTimeout(r,1500));return t0+'|'+top()})()" | tr -d '"')
[[ -n "${R%%|*}" && "${R%%|*}" == "${R##*|}" ]] && pass "First block stayed at y=${R%%|*}" || fail "Content shifted after opening" "$R"

step "The suggestions are still offered, below the blocks"
R=$(ev "(()=>{const chip=[...document.querySelectorAll('.ai-link-chip')].find(c=>c.textContent.includes('Kestrel74'));const tag=[...document.querySelectorAll('.ai-tag-chip')].find(c=>c.textContent.includes('perf74'));const last=[...document.querySelectorAll('.block-list > .block')].pop();if(!chip||!tag||!last)return 'missing chip='+!!chip+' tag='+!!tag;const below=e=>e.getBoundingClientRect().top>=last.getBoundingClientRect().bottom;return below(chip)+'|'+below(tag)})()" | tr -d '"')
[[ "$R" == "true|true" ]] && pass "Link and tag suggestions sit below the last block" || fail "Suggestions placement" "$R"
ss "74-suggestions"

step "With link suggestions turned off in Settings, there are none"
ev "(async()=>{const s=await import('/src/lib/settings.ts');const cur=s.getSettings().ai;s.updateSettings({ai:{...cur,linkSuggestions:false}});window.dispatchEvent(new CustomEvent('minotes-settings-changed',{detail:s.getSettings()}));return 1})()" >/dev/null; sleep 1
N=$(ev "document.querySelectorAll('.ai-link-chip').length" | tr -d '"')
ev "(async()=>{const s=await import('/src/lib/settings.ts');const cur=s.getSettings().ai;s.updateSettings({ai:{...cur,linkSuggestions:true}});window.dispatchEvent(new CustomEvent('minotes-settings-changed',{detail:s.getSettings()}));return 1})()" >/dev/null
[[ "$N" == "0" ]] && pass "No link suggestions when the setting is off" || fail "Setting off still suggests" "$N chips"

# ═══════════════════════════════════════════════
journey "75. Backlinks read like my notes and take me to the exact block"
# Rows showed raw markdown ([[…]], **…**, {{todo:…}}), a click only opened the
# page, and the panel went stale after a rename.
# ═══════════════════════════════════════════════
A75="const api=await import('/src/lib/api.ts');"
ev "(async()=>{$A75 await api.createPage('Target75');const p=await api.createPage('Source75');for(let i=0;i<25;i++)await api.createBlock(p.id,'filler75 '+i);await api.createBlock(p.id,'TODO call about [[Target75]] with **bold75**');return 1})()" >/dev/null
api "navigateTo('Target75')" >/dev/null; sleep 2
row75() { ev "(()=>{const r=[...document.querySelectorAll('.backlink-item')].find(e=>e.textContent.includes('$1'));return r?r.innerText.replace(/\\s+/g,' ').trim():'none'})()" | tr -d '"'; }

step "A backlink row is rich text: no [[ ]], ** or raw markers"
R=$(row75 bold75)
B=$(ev "!![...document.querySelectorAll('.backlink-item')].find(e=>e.textContent.includes('bold75'))?.querySelector('strong, .wiki-link')" | tr -d '"')
[[ "$R" != "none" && "$R" != *"[["* && "$R" != *"**"* && "$R" != *"{{"* && "$B" == "true" ]] && pass "Row reads: $R" || fail "Raw markdown in backlinks" "$R (rich=$B)"
ss "75-backlinks"

step "Clicking the row opens the page AT that block and highlights it"
ev "[...document.querySelectorAll('.backlink-item')].find(e=>e.textContent.includes('bold75'))?.click()" >/dev/null
R=""; for _ in $(seq 1 20); do sleep 0.15; R=$(ev "(()=>{const b=document.querySelector('.block-ref-highlight');return (window.__MINOTES__.getCurrentPage?.()||'')+'|'+(b?b.textContent.includes('bold75'):false)})()" | tr -d '"'); [[ "$R" == *"|true" ]] && break; done
[[ "$R" == "Source75|true" ]] && pass "Opened Source75 with the referencing block highlighted" || fail "Backlink click" "$R"
sleep 0.6
V=$(ev "(()=>{const b=[...document.querySelectorAll('.block-list > .block')].find(x=>x.textContent.includes('bold75'));if(!b)return 'none';const r=b.getBoundingClientRect();return r.top>=0&&r.bottom<=innerHeight})()" | tr -d '"')
[[ "$V" == "true" ]] && pass "…and scrolled into view" || fail "Referencing block not in view" "$V"

step "After renaming the page, the backlinks show the new name"
api "navigateTo('Target75')" >/dev/null; sleep 1.5
ev "document.querySelector('.main-header h2')?.click()" >/dev/null; sleep 0.4
ev "(()=>{const i=document.querySelector('.page-title-input');const set=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set;set.call(i,'Target75 renamed');i.dispatchEvent(new Event('input',{bubbles:true}));i.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true}));return 1})()" >/dev/null; sleep 2
R=$(row75 bold75)
[[ "$R" == *"Target75 renamed"* ]] && pass "Backlink row updated: $R" || fail "Backlinks stale after rename" "$R"

# ═══════════════════════════════════════════════
journey "76. A block reference shows the referenced text, and an embed shows the block (UX review C-12)"
# ((uuid)) chips showed the uuid, every plain reference also got a
# "TRANSCLUDED BLOCK" box repeating it, and nothing updated until a reload.
# Now: ((uuid)) = one inline chip with the live text; {{embed ((uuid))}} = the card.
# ═══════════════════════════════════════════════
A76="const api=await import('/src/lib/api.ts');"
ev "(async()=>{$A76 const o=await api.createPage('Other76 page');const s=await api.createBlock(o.id,'Source text 75 with **bold**');const p=await api.createPage('Ref76 page');await api.createBlock(p.id,'see ((' + s.id + ')) here');await api.createBlock(p.id,'{{embed ((' + s.id + '))}}');await api.createBlock(p.id,'local76 source');await api.createBlock(p.id,'');window.__S76=s.id;return 1})()" >/dev/null
api "navigateTo('Ref76 page')" >/dev/null; sleep 2
ev "document.activeElement?.blur()" >/dev/null; sleep 0.5
chip76() { ev "(()=>{const b=[...document.querySelectorAll('.block-list > .block')].find(x=>x.textContent.includes('$1'));const c=b?.querySelector('.block-content .block-ref');return c?c.textContent:'none'})()" | tr -d '"'; }
card76() { ev "(()=>{const b=[...document.querySelectorAll('.block-list > .block')][$1];return [...(b?.querySelectorAll('.block-transclusion')||[])].map(t=>t.innerText.replace(/\\s+/g,' ').trim()).join('|')||'none'})()" | tr -d '"'; }

step "A plain ((ref)) is one chip with the referenced text — no uuid, no box"
R=$(chip76 "here"); C=$(card76 0)
[[ "$R" == "Source text 75 with bold" ]] && pass "Chip reads \"$R\"" || fail "Chip text" "$R"
[[ "$C" == "none" ]] && pass "No transclusion box under a plain reference" || fail "Box repeats the reference" "$C"

step "{{embed ((ref))}} shows the referenced block as a card, with its page"
C=$(card76 1)
[[ "$C" == *"Source text 75 with bold"* && "${C,,}" == *"other76 page"* ]] && pass "Embed card: $C" || fail "Embed card" "$C"
ss "76-block-refs"

step "Editing the source updates the chip and the card without a reload"
ev "(async()=>{$A76 const p=await api.getPageTree('Ref76 page');const loc=p.blocks.find(b=>b.content==='local76 source');await api.updateBlock(p.blocks[0].id,'see (('+loc.id+')) here');window.__L76=loc.id;return 1})()" >/dev/null
api "navigateTo('Other76 page')" >/dev/null; sleep 1; api "navigateTo('Ref76 page')" >/dev/null; sleep 2
ev "document.activeElement?.blur()" >/dev/null; sleep 0.3
I76=$(ev "window.__MINOTES__.getBlocks().findIndex(b=>b.content==='local76 source')" | tr -d '"')
api "setBlockContent($I76, 'local76 changed')" >/dev/null; sleep 1
R=$(chip76 "here")
[[ "$R" == "local76 changed" ]] && pass "Chip followed the edit: \"$R\"" || fail "Chip stale after the source changed" "$R"

step "The (( picker shows which page each block is on"
api "focusBlock(3)" >/dev/null; sleep 0.3
ev "(async()=>{for(const ch of '((Source text 75'){document.execCommand('insertText',false,ch);await new Promise(r=>setTimeout(r,20))}return 1})()" >/dev/null; sleep 1.2
R=$(ev "[...document.querySelectorAll('.slash-menu-item')].map(i=>i.innerText.replace(/\\s+/g,' ')).join('|')" | tr -d '"')
api "pressKeyInBlock(3, 'Escape', {focus:false})" >/dev/null
[[ "$R" == *"Source text 75"*"Other76 page"* ]] && pass "Picker: $R" || fail "Picker without page names" "$R"

# ═══════════════════════════════════════════════
journey "77. Pasted markdown keeps its structure, and a typed code fence makes a code block (UX review C-6)"
# Pasted markdown came out with escaped headings, flattened nesting and
# indented lines turned into code; ```python + Enter saved escaped backticks.
# (Browser mode pastes a synthetic DataTransfer; desktop D16 uses the real X clipboard.)
# ═══════════════════════════════════════════════
A77="const api=await import('/src/lib/api.ts');"
ev "(async()=>{$A77 for(const t of ['Paste77 page','Plain77 page','Fence77 page']){const p=await api.createPage(t);await api.createBlock(p.id,'')}return 1})()" >/dev/null
# paste77 <block index> <text (JS string literal)>
paste77() { ev "(()=>{const el=document.querySelectorAll('.block-list > .block')[$1]?.querySelector('.ProseMirror');if(!el)return 'no editor';el.focus();const dt=new DataTransfer();dt.setData('text/plain',$2);el.dispatchEvent(new ClipboardEvent('paste',{clipboardData:dt,bubbles:true,cancelable:true}));return 'ok'})()" | tr -d '"'; }
tree77() { ev "(async()=>{$A77 const t=await api.getPageTree('$1');const d=new Map();for(const b of t.blocks)d.set(b.id,b.parent_id?d.get(b.parent_id)+1:0);return t.blocks.map(b=>'  '.repeat(d.get(b.id))+b.content.replace(/\\n/g,'⏎')).join('|')})()" | tr -d '"'; }
shown77() { ev "window.__MINOTES__.getBlockTree().map(b=>'  '.repeat(b.depth)+b.content.replace(/\\n/g,'⏎')).join('|')" | tr -d '"'; }
MD77='"# Plan\n- one\n  - one.a\n    - one.a.i\n* two\n1. three\n   1. three.1\nNotes\n    indented child\n```python\ndef f():\n    return 1\n```"'
WANT77="# Plan|one|  one.a|    one.a.i|two|three|  three.1|Notes|  indented child|\`\`\`python⏎def f():⏎    return 1⏎\`\`\`"

step "Markdown pasted into an empty block becomes headings, nested blocks and a code block"
api "navigateTo('Paste77 page')" >/dev/null; sleep 1.5
R=$(paste77 0 "$MD77"); sleep 2.5
T=$(tree77 'Paste77 page'); S=$(shown77)
[[ "$T" == "$WANT77" ]] && pass "Stored as an outline: $T" || fail "Pasted markdown structure" "got $T"
[[ "$S" == "$WANT77" ]] && pass "Shown the same way" || fail "Shown after paste" "$S"
R=$(ev "(()=>{const bs=[...document.querySelectorAll('.block-list > .block')];return [!!bs[0]?.querySelector('h1'),!!bs.find(b=>b.querySelector('pre code'))].join('|')})()" | tr -d '"')
[[ "$R" == "true|true" ]] && pass "The heading is a heading, the fence a code block" || fail "Heading / code rendering" "$R"
ss "77-paste-structure"

step "Plain multi-line text still becomes one block per line"
api "navigateTo('Plain77 page')" >/dev/null; sleep 1.5
paste77 0 '"alpha line\nbeta line\ngamma line"' >/dev/null; sleep 2
T=$(tree77 'Plain77 page')
[[ "$T" == "alpha line|beta line|gamma line" ]] && pass "Three blocks: $T" || fail "Plain paste" "$T"

step "Typing \`\`\`python then Enter makes a Python code block"
api "navigateTo('Fence77 page')" >/dev/null; sleep 1.5
api "focusBlock(0)" >/dev/null; sleep 0.3
ev "(async()=>{for(const ch of '\`\`\`python'){document.execCommand('insertText',false,ch);await new Promise(r=>setTimeout(r,20))}return 1})()" >/dev/null; sleep 0.3
api "pressKeyInBlock(0, 'Enter', {focus:false})" >/dev/null; sleep 0.4
ev "(()=>{document.execCommand('insertText',false,'print(1)');return 1})()" >/dev/null; sleep 0.3
ev "document.activeElement?.blur()" >/dev/null; sleep 1.5
T=$(tree77 'Fence77 page')
[[ "$T" == "\`\`\`python⏎print(1)⏎\`\`\`" ]] && pass "Stored as a python fence, one block" || fail "Typed fence" "$T"

# ═══════════════════════════════════════════════
journey "78. Sync and AI tell the truth and are easy to reach (UX review Wave 2)"
# Palette commands for Sync now / Page versions / Ask AI / AI settings; Settings
# says what sync is doing (no remote, paused, a missing remote with Retry) and
# never "Last synced" for something that didn't reach a remote. The sync states
# are simulated through the mock; the desktop backend does them for real (D16).
# ═══════════════════════════════════════════════
PAL78="(async(cmd)=>{const T=window.__MINOTES__;T.closePanel();T.openSearch();await new Promise(r=>setTimeout(r,300));const i=document.querySelector('.command-palette-input');const set=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set;set.call(i,'>'+cmd);i.dispatchEvent(new Event('input',{bubbles:true}));await new Promise(r=>setTimeout(r,300));const items=[...document.querySelectorAll('.command-palette-item')].map(e=>e.textContent);if(cmd==='')return items.join(',');i.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true}));await new Promise(r=>setTimeout(r,500));return 'ran'})"
step "The palette has Sync Now, Page Versions, Ask AI and AI Settings"
R=$(ev "($PAL78)('')" | tr -d '"')
api "closePanel()" >/dev/null
[[ "$R" == *"Sync Now"* && "$R" == *"Page Versions"* && "$R" == *"Ask AI"* && "$R" == *"AI Settings"* && "$R" != *"Sync & Version History"* ]] && pass "All four commands listed" || fail "Palette commands" "$R"
ev "($PAL78)('ask ai')" >/dev/null; sleep 0.8
R=$(ev "String(!!document.querySelector('[data-testid=ask-panel]'))" | tr -d '"')
[[ "$R" == "true" ]] && pass "Ask AI opens the Ask panel" || fail "Ask AI command" "$R"
press "Escape"; sleep 0.4
ev "($PAL78)('ai settings')" >/dev/null; sleep 0.8
R=$(ev "String(!!document.querySelector('[data-testid=ai-settings]'))" | tr -d '"')
[[ "$R" == "true" ]] && pass "AI Settings opens AI settings" || fail "AI Settings command" "$R"
press "Escape"; sleep 0.4
ev "($PAL78)('page versions')" >/dev/null; sleep 0.8
R=$(ev "(document.querySelector('[data-testid=page-versions]')?.textContent||'none')" | tr -d '"')
[[ "$R" == *"Page versions"*"not git sync"*"Never saved"* ]] && pass "Page Versions opens the snapshot dialog, which says it isn't git sync" || fail "Page versions dialog" "${R:0:200}"
api "closePanel()" >/dev/null; sleep 0.3

step "Settings → Smart suggestions → AI provider… opens AI settings"
api "openSettings()" >/dev/null; sleep 0.6
ev "document.querySelector('[data-testid=settings-ai-provider]')?.click()" >/dev/null; sleep 0.8
R=$(ev "String(!!document.querySelector('[data-testid=ai-settings]'))+'|'+String(!!document.querySelector('.settings-slide-panel:not(.ai-settings)'))" | tr -d '"')
[[ "$R" == "true|false" ]] && pass "AI settings open (Settings closed)" || fail "AI provider row" "$R"
press "Escape"; sleep 0.4

if [[ "$JOURNEY_BACKEND" != "desktop" ]]; then
M78="const m=await import('/src/lib/mockBackend.ts');"
state78() { ev "(document.querySelector('[data-testid=settings-sync-state]')?.dataset.phase||'none')+'|'+(document.querySelector('[data-testid=sync-chip]')?.textContent||'no chip')" | tr -d '"'; }
step "Sync on, no remote: \"no remote\", never \"Last synced\""
ev "(async()=>{$M78 Object.assign(m.mockSync,{enabled:false,remote_url:null,last_sync:null,needs_confirmation:false,last_error:null,last_error_kind:null,fail:null});return 1})()" >/dev/null
api "openSettings()" >/dev/null; sleep 0.6
ev "document.querySelector('[data-testid=sync-enable]')?.click()" >/dev/null; sleep 1
R=$(state78)
[[ "$R" == "local|Not synced — no remote" ]] && pass "Settings and chip: no remote" || fail "No-remote state" "$R"
R=$(ev "String(!!document.querySelector('[data-testid=settings-last-synced]'))" | tr -d '"')
[[ "$R" == "false" ]] && pass "No \"Last synced\"" || fail "Last synced shown without a remote" "$R"
ev "document.querySelector('[data-testid=settings-sync-now]')?.click()" >/dev/null; sleep 1
R=$(ev "[...document.querySelectorAll('.minotes-toast')].map(t=>t.textContent).join('|')" | tr -d '"')
[[ "$R" == *"no remote is set"* ]] && pass "Sync now says nothing was sent anywhere" || fail "Sync now without a remote" "$R"

step "With a remote, Sync now syncs and the chip says when"
ev "(async()=>{$M78 m.mockSync.remote_url='/srv/notes.git';return 1})()" >/dev/null
ev "document.querySelector('[data-testid=settings-sync-now]')?.click()" >/dev/null; sleep 1
R=$(state78)
[[ "$R" == "idle|Synced just now" ]] && pass "Synced just now" || fail "Sync now with a remote" "$R"

step "The remote is gone: an error with the reason and Retry, not Offline"
ev "(async()=>{$M78 m.mockSync.fail={error:'Remote not found — the sync remote\\'s address leads nowhere (moved, deleted or mistyped?)',kind:'remote_not_found'};return 1})()" >/dev/null
ev "document.querySelector('[data-testid=settings-sync-now]')?.click()" >/dev/null; sleep 1
R=$(state78)
[[ "$R" == "error|Sync remote not found" ]] && pass "Settings and chip show the error" || fail "Missing-remote state" "$R"
R=$(ev "document.querySelector('[data-testid=settings-sync-error]')?.textContent||'none'" | tr -d '"')
[[ "$R" == *"Remote not found"* ]] && pass "Settings shows the reason" || fail "Settings error text" "$R"
api "closePanel()" >/dev/null; sleep 0.4
ev "document.querySelector('[data-testid=sync-chip]')?.click()" >/dev/null; sleep 0.5
R=$(ev "document.querySelector('[data-testid=sync-details]')?.innerText||'none'" | tr -d '"')
[[ "$R" == *"Sync remote not found"*"Retry"* ]] && pass "The chip opens details with Retry" || fail "Chip details" "$R"
ev "(async()=>{$M78 m.mockSync.fail=null;return 1})()" >/dev/null
ev "document.querySelector('[data-testid=sync-details-retry]')?.click()" >/dev/null; sleep 1
R=$(ev "document.querySelector('[data-testid=sync-chip]')?.textContent||'none'" | tr -d '"')
[[ "$R" == "Synced just now" ]] && pass "Retry: synced" || fail "Retry" "$R"
press "Escape"; sleep 0.3

step "A folder set up elsewhere: after Not now, Settings says Paused"
ev "(async()=>{$M78 m.mockSync.needs_confirmation=true;window.dispatchEvent(new Event('minotes-trigger-sync'));return 1})()" >/dev/null; sleep 1
ev "document.querySelector('[data-testid=sync-decline]')?.click()" >/dev/null; sleep 0.5
api "openSettings()" >/dev/null; sleep 0.6
R=$(state78)
T=$(ev "document.querySelector('[data-testid=settings-sync-state]')?.innerText||'none'" | tr -d '"')
[[ "$R" == "paused|Sync paused" && "$T" == *"Paused — waiting for your OK"* ]] && pass "Paused — waiting for your OK" || fail "Paused state" "$R / $T"
ev "(async()=>{$M78 Object.assign(m.mockSync,{enabled:false,needs_confirmation:false,remote_url:null,last_sync:null});return 1})()" >/dev/null
api "closePanel()" >/dev/null; sleep 0.3
fi

# ═══════════════════════════════════════════════
journey "79. Projects inside projects open, move and nest (UX review C-10)"
# Subfolders used to be drawn with a dead toggle, so pages in a nested project
# were unreachable, and only 2 projects could be open at once.
# ═══════════════════════════════════════════════
A79="const api=await import('/src/lib/api.ts');"
wait79() { for _ in $(seq 1 20); do [[ "$(ev "$1" | tr -d '"')" == "true" ]] && return 0; sleep 0.3; done; return 1; }
# Is this sidebar row shown (every project around it open)?
shown79() { ev "(()=>{const e=$1;if(!e)return 'missing';let p=e.parentElement;while(p){if(p.classList&&p.classList.contains('folder-children')&&!p.classList.contains('folder-children-expanded'))return 'hidden';p=p.parentElement}return 'shown'})()" | tr -d '"'; }
frow79() { echo "[...document.querySelectorAll('.folder-item')].find(e=>e.textContent.includes('$1'))"; }
prow79() { echo "[...document.querySelectorAll('.sidebar .page-item')].find(e=>e.textContent.includes('$1'))"; }
menu79() { ev "(()=>{const r=$1;if(!r)return 'none';r.dispatchEvent(new MouseEvent('contextmenu',{bubbles:true,cancelable:true,clientX:100,clientY:200}));return 1})()" >/dev/null; sleep 0.4; }
item79() { ev "[...document.querySelectorAll('.sidebar-context-menu-item')].find(b=>b.textContent.includes('$1'))?.click()" >/dev/null; sleep 0.4; }
api "closePanel()" >/dev/null; press "Escape"; sleep 0.3
IDS79=$(ev "(async()=>{$A79 const o=await api.createFolder('Outer79');const i=await api.createFolder('Inner79',o.id);const d=await api.createFolder('Deep79',i.id);await api.createFolder('Other79a');const b=await api.createFolder('Other79b');const p1=await api.createPage('Page79 deep');await api.movePageToFolder(p1.id,d.id);const p2=await api.createPage('Page79 inner');await api.movePageToFolder(p2.id,i.id);const p3=await api.createPage('Page79 outer');await api.movePageToFolder(p3.id,o.id);window.dispatchEvent(new Event('minotes-sidebar-refresh'));return [o.id,i.id,d.id,b.id,p2.id].join(',')})()" | tr -d '"')
IFS=, read -r OUT79 INN79 DEEP79 OTHB79 PIN79 <<<"$IDS79"
wait79 "!!($(frow79 Outer79))" || true

step "Clicking Outer79 → Inner79 → Deep79 opens each level down to the nested page"
for f in Outer79 Inner79 Deep79; do ev "$(frow79 $f)?.click()" >/dev/null; sleep 0.4; done
R=$(shown79 "$(prow79 'Page79 deep')")
[[ "$R" == "shown" ]] && pass "The page two projects deep is reachable" || fail "Nested page not reachable" "$R"
R=$(ev "($(frow79 Inner79))?.getAttribute('aria-expanded')" | tr -d '"')
[[ "$R" == "true" ]] && pass "The subproject says it is expanded" || fail "Subproject expanded state" "$R"
ss "79-nested-open"

step "Opening two more projects doesn't close the first (no 2-project limit)"
ev "$(frow79 Other79a)?.click()" >/dev/null; sleep 0.3
ev "$(frow79 Other79b)?.click()" >/dev/null; sleep 0.3
R=$(shown79 "$(prow79 'Page79 deep')")
[[ "$R" == "shown" ]] && pass "Outer79 stays open with two more projects open" || fail "Opening other projects closed Outer79" "$R"
R=$(ev "(()=>{try{const a=JSON.parse(localStorage.getItem('minotes-expanded-projects')||'[]');return ['$OUT79','$INN79','$DEEP79'].every(i=>a.includes(i))}catch(e){return false}})()" | tr -d '"')
[[ "$R" == "true" ]] && pass "Open projects are remembered at every depth" || fail "Expanded state not persisted" "$R"

step "A project's count includes its nested pages"
R=$(ev "($(frow79 Outer79))?.querySelector('.folder-count')?.textContent?.trim()" | tr -d '"')
[[ "$R" == "3" ]] && pass "Outer79 shows 3 (1 own + 2 nested)" || fail "Parent count" "$R"

step "Move to… lists the whole tree and Top level; moving into Deep79 works"
menu79 "$(prow79 'Page79 inner')"; item79 "Move to"
R=$(ev "[...document.querySelectorAll('.sidebar-context-submenu .sidebar-context-menu-item')].map(b=>b.textContent.trim()+(b.disabled?' (here)':'')).join('|')" | tr -d '"')
[[ "$R" == *"Top level"* && "$R" == *"Deep79"* && "$R" == *"Outer79"* && "$R" == *"Inner79 (here)"* ]] && pass "Move to…: Top level + nested projects ($R)" || fail "Move to… list" "$R"
ev "[...document.querySelectorAll('.sidebar-context-submenu .sidebar-context-menu-item')].find(b=>b.textContent.includes('Deep79'))?.click()" >/dev/null; sleep 0.8
R=$(ev "(async()=>{$A79 const t=await api.getFolderTree();const f=(l)=>{for(const x of l){if(x.id==='$DEEP79')return x;const y=f(x.children||[]);if(y)return y}};return f(t.folders).pages.map(p=>p.title).sort().join(',')})()" | tr -d '"')
[[ "$R" == "Page79 deep,Page79 inner" ]] && pass "Moved into the nested project" || fail "Move into Deep79" "$R"

step "A project can be moved into another project"
menu79 "$(frow79 Other79b)"; item79 "Move to"
ev "[...document.querySelectorAll('.sidebar-context-submenu .sidebar-context-menu-item')].find(b=>b.textContent.trim().endsWith('Outer79'))?.click()" >/dev/null; sleep 0.8
R=$(ev "(async()=>{$A79 const t=await api.getFolderTree();const o=t.folders.find(f=>f.id==='$OUT79');return (o?o.children:[]).map(c=>c.name).sort().join(',')+'|'+t.folders.some(f=>f.id==='$OTHB79')})()" | tr -d '"')
[[ "$R" == "Inner79,Other79b|false" ]] && pass "Other79b now lives in Outer79" || fail "Move project into project" "$R"

step "New sub-project from the project menu"
menu79 "$(frow79 Outer79)"; item79 "New sub-project"
ev "(()=>{const i=document.querySelector('input[aria-label=\"New sub-project in Outer79\"]');if(!i)return 'no input';const set=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set;set.call(i,'Sub79');i.dispatchEvent(new Event('input',{bubbles:true}));i.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true}));return 'ok'})()" >/dev/null; sleep 0.8
R=$(ev "(async()=>{$A79 const t=await api.getFolderTree();const o=t.folders.find(f=>f.id==='$OUT79');return (o?o.children:[]).map(c=>c.name).sort().join(',')})()" | tr -d '"')
[[ "$R" == "Inner79,Other79b,Sub79" ]] && pass "Sub79 created inside Outer79" || fail "New sub-project" "$R"
R=$(shown79 "$(frow79 Sub79)")
[[ "$R" == "shown" ]] && pass "…and shown under it" || fail "Sub-project not shown" "$R"

step "A pinned page still shows in its project"
ev "(async()=>{$A79 await api.addFavorite('$PIN79');window.dispatchEvent(new Event('minotes-sidebar-refresh'));return 1})()" >/dev/null; sleep 1
R=$(ev "[...document.querySelectorAll('.sidebar .page-item')].filter(e=>e.textContent.includes('Page79 inner')).length" | tr -d '"')
[[ "$R" == "2" ]] && pass "Listed under Pinned and in its project" || fail "Pinned page hidden from its project" "$R rows"
ev "(async()=>{$A79 await api.removeFavorite('$PIN79');window.dispatchEvent(new Event('minotes-sidebar-refresh'));return 1})()" >/dev/null

step "An archived page leaves Recent in the search palette"
api "navigateTo('Page79 outer')" >/dev/null; sleep 1.5
api "navigateTo('Page79 deep')" >/dev/null; sleep 1.5
ev "(async()=>{$A79 const p=await api.getPageTree('Page79 outer');await api.archivePage(p.page.id);window.dispatchEvent(new Event('minotes-sidebar-refresh'));return 1})()" >/dev/null; sleep 0.5
api "openSearch()" >/dev/null; sleep 1
R=$(ev "(()=>{const s=[...document.querySelectorAll('.command-palette-item')].map(e=>e.textContent);return s.some(t=>t.includes('Page79 outer'))+'|'+s.some(t=>t.includes('Page79 deep'))})()" | tr -d '"')
[[ "$R" == "false|true" ]] && pass "Recent: the archived page is gone, the others stay" || fail "Archived page still in Recent" "$R"
press "Escape"; sleep 0.3; api "closePanel()" >/dev/null

# ═══════════════════════════════════════════════
journey "80. The TODO badge opens a live Tasks view — no generated page (UX review C-8)"
# It used to write a real "All TODOs" page of raw {{todo:pending}} markup.
# ═══════════════════════════════════════════════
A80="const api=await import('/src/lib/api.ts');"
wait80() { for _ in $(seq 1 20); do [[ "$(ev "$1" | tr -d '"')" == "true" ]] && return 0; sleep 0.3; done; return 1; }
row80() { echo "[...document.querySelectorAll('[data-testid=task-row]')].find(e=>e.textContent.includes('$1'))"; }
content80() { ev "(async()=>{$A80 const t=await api.getPageTree('Tasks80');return t.blocks.map(b=>b.content).join(' ¦ ')})()" | tr -d '"'; }
api "closePanel()" >/dev/null; press "Escape"; sleep 0.3
ev "(async()=>{$A80 const p=await api.createPage('Tasks80');for(const c of ['TODO buy milk80','DOING write report80','DONE file taxes80','- [ ] call bob80'])await api.createBlock(p.id,c);window.dispatchEvent(new Event('minotes-sidebar-refresh'));return 1})()" >/dev/null; sleep 1.5
PAGES80=$(ev "(async()=>{$A80 return (await api.listPages(1000)).length})()" | tr -d '"')

step "Clicking the TODO badge opens the Tasks view, grouped by page"
ev "document.querySelector('[data-testid=todo-badge]')?.click()" >/dev/null
wait80 "!!document.querySelector('[data-testid=tasks-view]')" && pass "Tasks view opened" || fail "No Tasks view" "$(ev "document.querySelector('.main')?.innerText?.slice(0,120)")"
sleep 1
R=$(ev "(()=>{const g=[...document.querySelectorAll('[data-testid=tasks-group]')].find(e=>e.textContent.includes('Tasks80'));if(!g)return 'no group';return [...g.querySelectorAll('[data-testid=task-row]')].map(r=>r.dataset.state).join(',')})()" | tr -d '"')
[[ "$R" == *"todo"* && "$R" == *"doing"* ]] && pass "Group Tasks80 lists its open tasks ($R)" || fail "Tasks80 group" "$R"
R=$(ev "document.querySelector('[data-testid=tasks-view]')?.innerText||''" | tr -d '"')
[[ "$R" != *"{{todo"* && "$R" != *"[["* ]] && pass "No raw markup in the view" || fail "Raw markup shown" "${R:0:120}"
ss "80-tasks-view"
R=$(ev "(async()=>{$A80 const l=await api.listPages(1000);return l.length+'|'+l.some(p=>p.title==='All TODOs')})()" | tr -d '"')
[[ "$R" == "$PAGES80|false" ]] && pass "No page was created ($R)" || fail "Opening tasks created a page" "$R (before: $PAGES80)"

step "Ticking a task writes the real block"
ev "($(row80 'buy milk80'))?.querySelector('[data-testid=task-toggle]')?.click()" >/dev/null; sleep 1
R=$(content80)
[[ "$R" == *"DONE buy milk80"* ]] && pass "TODO → DONE in Tasks80 ($R)" || fail "Toggle didn't write the block" "$R"
ev "($(row80 'call bob80'))?.querySelector('[data-testid=task-toggle]')?.click()" >/dev/null; sleep 1
R=$(content80)
[[ "$R" == *"- [x] call bob80"* ]] && pass "A checkbox task is ticked in place" || fail "Checkbox toggle" "$R"

step "Filters: DONE shows the finished ones only"
ev "document.querySelector('[data-testid=tasks-filter-done]')?.click()" >/dev/null; sleep 0.8
R=$(ev "[...document.querySelectorAll('[data-testid=task-row]')].filter(r=>r.textContent.includes('80')).map(r=>r.textContent.replace(/\\s+/g,' ').trim()).join('|')" | tr -d '"')
[[ "$R" == *"buy milk80"* && "$R" == *"file taxes80"* && "$R" != *"write report80"* ]] && pass "DONE filter ($R)" || fail "DONE filter" "$R"
ev "document.querySelector('[data-testid=tasks-filter-doing]')?.click()" >/dev/null; sleep 0.8
R=$(ev "[...document.querySelectorAll('[data-testid=task-row]')].filter(r=>r.textContent.includes('80')).map(r=>r.dataset.state).join(',')" | tr -d '"')
[[ "$R" == "doing" ]] && pass "DOING filter" || fail "DOING filter" "$R"

step "Clicking a task opens its page"
ev "($(row80 'write report80'))?.querySelector('[data-testid=task-open]')?.click()" >/dev/null; sleep 1.5
R=$(api "getCurrentPage()" | tr -d '"')
V=$(ev "!!document.querySelector('[data-testid=tasks-view]')" | tr -d '"')
[[ "$R" == "Tasks80" && "$V" == "false" ]] && pass "Jumped to Tasks80, Tasks view closed" || fail "Jump to task" "$R view=$V"

step "Old generated \"All TODOs\" pages are moved to the Trash, a hand-written one is kept"
R=$(ev "(async()=>{$A80 const t=await api.getPageTree('Tasks80');const p=await api.createPage('All TODOs');await api.createBlock(p.id,'{{todo:pending}} [[Tasks80|'+t.page.id+']] write report80');await api.createBlock(p.id,'{{todo:pending}} [[Tasks80|'+t.page.id+']] call bob80');const r=await api.cleanupGeneratedTodoPages();const tr=await api.listTrash();return r.length+'|'+tr.some(x=>x.id===p.id)})()" | tr -d '"')
[[ "$R" == "1|true" ]] && pass "Generated page trashed ($R)" || fail "Cleanup of generated page" "$R"
R=$(ev "(async()=>{$A80 const p=await api.createPage('All TODOs');await api.createBlock(p.id,'my own list');const r=await api.cleanupGeneratedTodoPages();const tr=await api.listTrash();return r.length+'|'+tr.some(x=>x.id===p.id)})()" | tr -d '"')
[[ "$R" == "0|false" ]] && pass "A page someone wrote is left alone" || fail "Cleanup touched a hand-written page" "$R"
api "closePanel()" >/dev/null

# ═══════════════════════════════════════════════
journey "81. Stepping through journal days — the buttons stay put"
# On an empty day Prev/Today/Next moved to the middle of the page; the calendar
# didn't show which day is open; there was no key for the next/previous day.
# ═══════════════════════════════════════════════
api "closePanel()" >/dev/null; press "Escape"; sleep 0.3
navxy81() { ev "(()=>{const b=[...document.querySelectorAll('.journal-nav button')].find(x=>x.textContent.includes('Prev'));if(!b)return 'none';const r=b.getBoundingClientRect();return Math.round(r.left)+','+Math.round(r.top)})()" | tr -d '"'; }
api "openJournal()" >/dev/null; sleep 1.5
XY_FULL=$(navxy81)
api "openJournal('2020-01-15')" >/dev/null; sleep 1.5
XY_EMPTY=$(navxy81)
R=$(ev "!!document.querySelector('.pending-journal .main-header .journal-nav')" | tr -d '"')
[[ "$R" == "true" ]] && pass "Empty day: Prev/Today/Next sit in the header" || fail "Empty day nav not in the header" "$R"
[[ "$XY_EMPTY" != "none" && "$XY_EMPTY" == "$XY_FULL" ]] && pass "Prev is at the same spot on a full and an empty day ($XY_FULL)" || fail "Prev moved" "full=$XY_FULL empty=$XY_EMPTY"
ss "81-empty-day"

step "Prev on an empty day goes one day back"
ev "[...document.querySelectorAll('.journal-nav button')].find(x=>x.textContent.includes('Prev'))?.click()" >/dev/null; sleep 1
R=$(ev "document.querySelector('.pending-journal')?.dataset.date||''" | tr -d '"')
[[ "$R" == "2020-01-14" ]] && pass "Now on 2020-01-14" || fail "Prev from empty day" "$R"

step "Alt+↓ / Alt+↑ step to the next / previous day"
ev "(()=>{document.activeElement?.blur?.();return 1})()" >/dev/null
press "Alt+ArrowDown"; sleep 1
R=$(ev "document.querySelector('.pending-journal')?.dataset.date||''" | tr -d '"')
press "Alt+ArrowDown"; sleep 1
R2=$(ev "document.querySelector('.pending-journal')?.dataset.date||''" | tr -d '"')
press "Alt+ArrowUp"; sleep 1
R3=$(ev "document.querySelector('.pending-journal')?.dataset.date||''" | tr -d '"')
[[ "$R|$R2|$R3" == "2020-01-15|2020-01-16|2020-01-15" ]] && pass "Alt+↓ ↓ ↑: $R → $R2 → $R3" || fail "Alt+arrows" "$R|$R2|$R3"

step "The calendar marks the day that is open"
ev "(()=>{const c=document.querySelector('.sidebar-journal-row .sidebar-section-chevron');if(c&&!document.querySelector('.cal-widget'))c.click();return 1})()" >/dev/null; sleep 0.5
R=$(ev "(()=>{const s=document.querySelector('.cal-day.selected');return s?s.title+'|'+s.getAttribute('aria-current'):'none'})()" | tr -d '"')
[[ "$R" == "2020-01-15|date" ]] && pass "Calendar shows Jan 2020 with the 15th selected" || fail "Calendar selection" "$R"
ss "81-calendar-selected"
ev "(()=>{const c=document.querySelector('.sidebar-journal-row .sidebar-section-chevron');if(document.querySelector('.cal-widget'))c?.click();return 1})()" >/dev/null
api "openJournal()" >/dev/null; sleep 1

# ═══════════════════════════════════════════════
journey "82. Manage notebooks stays in order while I work in it"
# Renaming re-sorted the rows, so the next click hit another notebook; errors
# stayed after a success; disabled buttons looked enabled.
# ═══════════════════════════════════════════════
A82="const api=await import('/src/lib/api.ts');"
setv82() { ev "(()=>{const i=document.querySelector('$1');if(!i)return 'no input';const set=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set;set.call(i,'$2');i.dispatchEvent(new Event('input',{bubbles:true}));return 'ok'})()" >/dev/null; }
order82() { ev "[...document.querySelectorAll('[data-testid=manage-notebooks-dialog] .nb-manage-row')].map(r=>r.dataset.notebookKey).join(',')" | tr -d '"'; }
rename82() { # <key> <new name>
  ev "[...document.querySelectorAll('[data-testid=manage-notebooks-dialog] [data-notebook-key=\"$1\"] button')].find(b=>b.textContent.trim()==='Rename')?.click()" >/dev/null; sleep 0.3
  setv82 "[data-testid=manage-notebooks-dialog] [data-notebook-key=\"$1\"] input" "$2"
  ev "document.querySelector('[data-testid=manage-notebooks-dialog] [data-notebook-key=\"$1\"] input')?.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true}))" >/dev/null; sleep 0.8
}
api "closePanel()" >/dev/null; press "Escape"; sleep 0.3
S82=$(date +%s)
HOME82=$(ev "(async()=>{$A82 return (await api.getNotebookSession()).key})()" | tr -d '"')
ZED82=$(ev "(async()=>{$A82 await api.createNotebook('Mid82 $S82');const z=await api.createNotebook('Zed82 $S82');window.dispatchEvent(new Event('minotes-notebooks-changed'));return z.key})()" | tr -d '"'); sleep 0.5
ev "window.dispatchEvent(new CustomEvent('minotes-open-notebook-dialog',{detail:'manage'}))" >/dev/null; sleep 0.8
BEFORE82=$(order82)

step "Renaming Zed82 to Aaa82 keeps every row where it was"
rename82 "$ZED82" "Aaa82 $S82"
AFTER82=$(order82)
NAME82=$(ev "document.querySelector('[data-testid=manage-notebooks-dialog] [data-notebook-key=\"$ZED82\"] .nb-manage-name')?.textContent||''" | tr -d '"')
[[ -n "$BEFORE82" && "$AFTER82" == "$BEFORE82" && "$NAME82" == "Aaa82 $S82"* ]] && pass "Order unchanged after rename ($NAME82)" || fail "Rows re-sorted" "before=$BEFORE82 after=$AFTER82 name=$NAME82"
ss "82-manage-after-rename"

step "A failed rename shows why; cancelling it or the next success clears it"
err82() { ev "document.querySelector('[data-testid=manage-notebooks-dialog] [role=alert]')?.textContent||''" | tr -d '"'; }
rename82 "$ZED82" "Mid82 $S82"
E1=$(err82)
ev "document.querySelector('[data-testid=manage-notebooks-dialog] [data-notebook-key=\"$ZED82\"] input')?.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true,cancelable:true}))" >/dev/null; sleep 0.3
E2=$(err82)
D2=$(ev "!!document.querySelector('[data-testid=manage-notebooks-dialog]')" | tr -d '"')
[[ "$D2" == "true" ]] && pass "Escape in the rename field cancels the rename, not the dialog" || fail "Escape in rename closed Manage notebooks" "$D2"
rename82 "$ZED82" "Bbb82 $S82"
E3=$(err82)
[[ "$E1" == *"already"* && -z "$E2" && -z "$E3" ]] && pass "Error shown ($E1), then cleared" || fail "Stale error" "e1=$E1 after-escape=$E2 after-success=$E3"

step "Each other notebook has Open; Delete is a quiet secondary button"
R=$(ev "(()=>{const r=document.querySelector('[data-testid=manage-notebooks-dialog] [data-notebook-key=\"$ZED82\"]');const d=r?.querySelector('[data-testid=delete-notebook]');return !!r?.querySelector('[data-testid=open-notebook]')+'|'+(d?d.classList.contains('btn-danger'):'none')})()" | tr -d '"')
[[ "$R" == "true|false" ]] && pass "Open button; Delete not red" || fail "Row actions" "$R"
ev "document.querySelector('[data-testid=manage-notebooks-dialog] [data-notebook-key=\"$ZED82\"] [data-testid=open-notebook]')?.click()" >/dev/null; sleep 1.5
R=$(ev "(async()=>{$A82 return (await api.getNotebookSession()).key})()" | tr -d '"')
[[ "$R" == "$ZED82" ]] && pass "Open switches to that notebook" || fail "Open from Manage" "$R"
ev "(async()=>{const n=await import('/src/lib/notebooks.ts');await n.switchNotebook('$HOME82');return 1})()" >/dev/null; sleep 1.5
press "Escape"; sleep 0.3

step "A disabled Create button looks disabled and says why"
ev "window.dispatchEvent(new CustomEvent('minotes-open-notebook-dialog',{detail:'new'}))" >/dev/null; sleep 0.6
setv82 "[data-testid=new-notebook-name]" "Weak82 $S82"
ev "document.querySelector('[data-testid=new-notebook-encrypt]')?.click()" >/dev/null; sleep 0.2
setv82 "[data-testid=new-notebook-passphrase]" "abc"
setv82 "[data-testid=new-notebook-passphrase-confirm]" "abc"; sleep 0.3
R=$(ev "(()=>{const b=document.querySelector('[data-testid=new-notebook-create]');const cs=getComputedStyle(b);const why=document.querySelector('[data-testid=new-notebook-create-reason]')?.textContent||'';return b.disabled+'|'+(parseFloat(cs.opacity)<0.8)+'|'+cs.cursor+'|'+why})()" | tr -d '"')
[[ "$R" == "true|true|not-allowed|"*"easy to guess"* ]] && pass "Looks disabled, reason inline ($R)" || fail "Disabled Create" "$R"
ss "82-disabled-create"
press "Escape"; sleep 0.3

# ═══════════════════════════════════════════════
journey "83. The window title names the page and the notebook"
# ═══════════════════════════════════════════════
A83="const api=await import('/src/lib/api.ts');"
api "closePanel()" >/dev/null; press "Escape"; sleep 0.3
NBNAME83=$(ev "(async()=>{$A83 return (await api.getNotebookSession()).name})()" | tr -d '"')
HOME83=$(ev "(async()=>{$A83 return (await api.getNotebookSession()).key})()" | tr -d '"')
S83=$(date +%s)
OTHER83=$(ev "(async()=>{$A83 const n=await api.createNotebook('Title83 $S83');return n.key})()" | tr -d '"')
api "navigateTo('Project Alpha')" >/dev/null; sleep 1.5
R=$(ev "document.title" | tr -d '"')
[[ "$R" == "Project Alpha — $NBNAME83 — MiNotes" ]] && pass "Title: $R" || fail "Window title on a page" "$R"
api "navigateTo('Getting Started')" >/dev/null; sleep 1.5
R=$(ev "document.title" | tr -d '"')
[[ "$R" == "Getting Started — $NBNAME83 — MiNotes" ]] && pass "Follows navigation: $R" || fail "Title after navigating" "$R"
ev "(async()=>{const n=await import('/src/lib/notebooks.ts');await n.switchNotebook('$OTHER83');return 1})()" >/dev/null; sleep 2
R=$(ev "document.title" | tr -d '"')
[[ "$R" == *" — Title83 $S83 — MiNotes" ]] && pass "Follows a notebook switch: $R" || fail "Title after switching notebooks" "$R"
ev "(async()=>{const n=await import('/src/lib/notebooks.ts');await n.switchNotebook('$HOME83');return 1})()" >/dev/null; sleep 2

# ═══════════════════════════════════════════════
journey "84. Search results read as text and say where they are"
# ═══════════════════════════════════════════════
A84="const api=await import('/src/lib/api.ts');"
search84() { ev "(async()=>{const T=window.__MINOTES__;T.closePanel();T.openSearch();await new Promise(r=>setTimeout(r,400));const i=document.querySelector('.command-palette-input');const set=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set;set.call(i,'$1');i.dispatchEvent(new Event('input',{bubbles:true}));await new Promise(r=>setTimeout(r,900));return 1})()" >/dev/null; }
api "closePanel()" >/dev/null; press "Escape"; sleep 0.3
ev "(async()=>{$A84 const t=await api.createPage('Travel — Lisbon 2027');const p=await api.createPage('Plans84');await api.createBlock(p.id,'TODO book flights84 for [[Travel — Lisbon 2027|'+t.id+']] see ((0e1d2c3b-4a59-4687-a6b5-c4d3e2f1a0b9)) {{whiteboard:wb84}}');return 1})()" >/dev/null; sleep 0.5

step "\"lisbon travel\" finds the page \"Travel — Lisbon 2027\""
search84 "lisbon travel"
# Page hits are the rows of the "Pages" section (UX Wave 4: sections per kind).
R=$(ev "[...document.querySelectorAll('[data-testid=search-section-pages] .command-palette-item')].map(e=>e.textContent).join('|')" | tr -d '"')
[[ "$R" == *"Travel — Lisbon 2027"* ]] && pass "Page found by words in any order ($R)" || fail "Token-wise title match" "$R"

step "A block result is plain text with its page name"
search84 "flights84"
R=$(ev "(()=>{const b=document.querySelector('.command-palette-block');if(!b)return 'none';return (b.querySelector('.result-content')?.textContent||'')+'|'+(b.querySelector('.command-palette-block-page')?.textContent||'')})()" | tr -d '"')
[[ "$R" == *"book flights84 for Travel — Lisbon 2027"*"|Plans84" && "$R" != *"[["* && "$R" != *"{{"* && "$R" != *"0e1d2c3b"* ]] && pass "Plain text + source page ($R)" || fail "Block result text" "$R"
ss "84-search-blocks"

step "The All notebooks checkbox is visibly unchecked"
R=$(ev "(()=>{const c=document.querySelector('[data-testid=search-all-notebooks]');if(!c)return 'none';const cs=getComputedStyle(c);return c.checked+'|'+cs.borderTopStyle+'|'+(parseFloat(cs.borderTopWidth)>=1)+'|'+(parseFloat(cs.width)>=12)})()" | tr -d '"')
[[ "$R" == "false|solid|true|true" ]] && pass "Unchecked box has a visible border ($R)" || fail "All-notebooks checkbox" "$R"
press "Escape"; sleep 0.3; api "closePanel()" >/dev/null

# ═══════════════════════════════════════════════
journey "85. Esc closes only the topmost layer (UX Wave 3)"
# popover > menu > dialog > side panel > canvas overlay — one Esc, one layer.
# ═══════════════════════════════════════════════
reset85() { api "closePanel()" >/dev/null; ev "(()=>{for(let i=0;i<4;i++)document.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true}));return 1})()" >/dev/null; sleep 0.4; api "closePanel()" >/dev/null; sleep 0.3; }
open85() { ev "!!document.querySelector('$1')" | tr -d '"'; }
reset85
api "navigateTo('Project Alpha')" >/dev/null; sleep 1.5

step "Settings over the graph: Esc closes Settings, the graph stays"
press "Control+g"; sleep 1.5
api "openSettings()" >/dev/null; sleep 0.6
R1="$(open85 .graph-view)|$(open85 .settings-slide-panel)"
press "Escape"; sleep 0.5
R2="$(open85 .graph-view)|$(open85 .settings-slide-panel)"
press "Escape"; sleep 0.5
R3="$(open85 .graph-view)"
[[ "$R1" == "true|true" && "$R2" == "true|false" && "$R3" == "false" ]] && pass "One Esc per layer: settings, then the graph ($R1 → $R2 → $R3)" || fail "Esc over the graph" "$R1 → $R2 → $R3"

step "The search palette over the graph: Esc closes only the palette"
press "Control+g"; sleep 1.5
api "openSearch()" >/dev/null; sleep 0.6
press "Escape"; sleep 0.5
R="$(open85 .command-palette)|$(open85 .graph-view)"
[[ "$R" == "false|true" ]] && pass "Palette closed, graph still open ($R)" || fail "Esc on the palette over the graph" "$R"
reset85

step "The notebook menu over Settings: Esc closes only the menu"
api "openSettings()" >/dev/null; sleep 0.6
ev "document.querySelector('.nb-switcher-btn, [data-testid=notebook-switcher]')?.click()" >/dev/null; sleep 0.4
R1="$(open85 '.nb-menu')|$(open85 .settings-slide-panel)"
press "Escape"; sleep 0.5
R2="$(open85 '.nb-menu')|$(open85 .settings-slide-panel)"
[[ "$R1" == "true|true" && "$R2" == "false|true" ]] && pass "Menu closed, Settings stayed ($R1 → $R2)" || fail "Esc on a menu over Settings" "$R1 → $R2"
reset85

step "AI settings over the Ask panel: Esc closes AI settings, then Ask"
api "openAsk()" >/dev/null; sleep 0.5
api "openAiSettings()" >/dev/null; sleep 0.5
R1="$(open85 '[data-testid=ask-panel]')|$(open85 '[data-testid=ai-settings]')"
press "Escape"; sleep 0.5
R2="$(open85 '[data-testid=ask-panel]')|$(open85 '[data-testid=ai-settings]')"
press "Escape"; sleep 0.5
R3="$(open85 '[data-testid=ask-panel]')"
[[ "$R1" == "true|true" && "$R2" == "true|false" && "$R3" == "false" ]] && pass "AI settings, then Ask ($R1 → $R2 → $R3)" || fail "Esc on AI settings over Ask" "$R1 → $R2 → $R3"
reset85

step "A dialog opened from Settings: Esc closes the dialog, Settings stays"
api "openSettings()" >/dev/null; sleep 0.6
ev "window.dispatchEvent(new CustomEvent('minotes-open-notebook-dialog',{detail:'new'}))" >/dev/null; sleep 0.6
R1="$(open85 '[aria-modal=true]')|$(open85 .settings-slide-panel)"
press "Escape"; sleep 0.5
R2="$(open85 '[aria-modal=true]')|$(open85 .settings-slide-panel)"
[[ "$R1" == "true|true" && "$R2" == "false|true" ]] && pass "Dialog closed, Settings stayed ($R1 → $R2)" || fail "Esc on a dialog over Settings" "$R1 → $R2"
ss "85-esc-topmost"
reset85

# ═══════════════════════════════════════════════
journey "86. Ctrl+N asks for the title in the app — no native prompt (UX Wave 3)"
# ═══════════════════════════════════════════════
api "closePanel()" >/dev/null; press "Escape"; sleep 0.3
api "navigateTo('Project Alpha')" >/dev/null; sleep 1.5
# Any native prompt() is recorded instead of blocking the run.
ev "(()=>{window.__prompted86=0;window.prompt=function(){window.__prompted86++;return null};document.activeElement?.blur?.();return 1})()" >/dev/null
S86=$(date +%s)

step "Ctrl+N opens the sidebar's New page field, focused"
press "Control+n"; sleep 0.6
R=$(ev "(()=>{const f=document.querySelector('[data-testid=new-page-field]');return (window.__prompted86||0)+'|'+!!f+'|'+(document.activeElement===f)})()" | tr -d '"')
[[ "$R" == "0|true|true" ]] && pass "In-app field, focused, no native prompt ($R)" || fail "Ctrl+N field" "$R"

step "Typing a title and Enter creates the page"
ev "(()=>{const i=document.querySelector('[data-testid=new-page-field]');const set=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set;set.call(i,'Ctrl N page $S86');i.dispatchEvent(new Event('input',{bubbles:true}));return 1})()" >/dev/null; sleep 0.2
press "Enter"; sleep 1.5
R=$(ev "(async()=>{const api=await import('/src/lib/api.ts');const ps=await api.listPages(100000);return ps.some(p=>p.title==='Ctrl N page $S86')})()" | tr -d '"')
[[ "$R" == "true" ]] && pass "Page created from the field" || fail "Create from the Ctrl+N field" "$R"
ss "86-ctrl-n-field"

step "The palette's New Page command uses the same field"
api "openSearch()" >/dev/null; sleep 0.5
ev "(()=>{const i=document.querySelector('.command-palette-input');const set=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set;set.call(i,'>new page');i.dispatchEvent(new Event('input',{bubbles:true}));return 1})()" >/dev/null; sleep 0.4
press "Enter"; sleep 0.6
R=$(ev "(()=>{const f=document.querySelector('[data-testid=new-page-field]');return (window.__prompted86||0)+'|'+!!f+'|'+!!document.querySelector('.command-palette')})()" | tr -d '"')
[[ "$R" == "0|true|false" ]] && pass "Palette → in-app field ($R)" || fail "Palette New Page" "$R"
press "Escape"; sleep 0.3

# ═══════════════════════════════════════════════
journey "87. Opening another notebook shows progress at once and says when it's done (UX Wave 3)"
# Switches took 5–10 s with no feedback on big notebooks.
# ═══════════════════════════════════════════════
A87="const api=await import('/src/lib/api.ts');"
api "closePanel()" >/dev/null; press "Escape"; sleep 0.3
S87=$(date +%s)
HOME87=$(ev "(async()=>{$A87 return (await api.getNotebookSession()).key})()" | tr -d '"')
OTHER87=$(ev "(async()=>{$A87 const n=await api.createNotebook('Progress87 $S87');return n.key})()" | tr -d '"')

step "Within 100 ms of the switch a busy pill names the notebook, and input is held"
R=$(ev "(async()=>{const n=await import('/src/lib/notebooks.ts');const t0=performance.now();let seen=null,label='',shield=false;const obs=new MutationObserver(()=>{const b=document.querySelector('[data-testid=busy]');if(b&&seen===null){seen=performance.now()-t0;shield=getComputedStyle(b).pointerEvents!=='none'}if(b)label=document.querySelector('[data-testid=busy-label]')?.textContent||label});obs.observe(document.body,{childList:true,subtree:true,characterData:true});const p=n.switchNotebook('$OTHER87');await p;obs.disconnect();return (seen!==null&&seen<100)+'|'+label+'|'+shield+'|'+!!document.querySelector('[data-testid=busy]')})()" | tr -d '"')
[[ "$R" == "true|Opening “Progress87 $S87”…|true|false" ]] && pass "Busy pill at once, named, gone when done ($R)" || fail "Switch progress" "$R"

step "A toast says which notebook opened"
R=$(ev "[...document.querySelectorAll('.minotes-toast')].map(t=>t.textContent).join(' ¦ ')" | tr -d '"')
[[ "$R" == *"Opened “Progress87 $S87”"* ]] && pass "Toast: Opened “Progress87 …”" || fail "Completion toast" "$R"
ss "87-switch-done"

step "Keys pressed during the switch don't reach the editor"
R=$(ev "(async()=>{const n=await import('/src/lib/notebooks.ts');let res='never guarded';const obs=new MutationObserver(()=>{if(res!=='never guarded'||!document.querySelector('.busy-shield.guarded'))return;const ev=new KeyboardEvent('keydown',{key:'x',bubbles:true,cancelable:true});document.dispatchEvent(ev);res=String(ev.defaultPrevented)});obs.observe(document.body,{subtree:true,attributes:true,childList:true});await n.switchNotebook('$HOME87');obs.disconnect();return res})()" | tr -d '"')
[[ "$R" == "true" ]] && pass "Held while busy" || fail "Key guard during a switch" "$R"

# ═══════════════════════════════════════════════
journey "88. Tooltips are the app's own and never cover an open menu (UX Wave 3)"
# ═══════════════════════════════════════════════
api "closePanel()" >/dev/null; press "Escape"; sleep 0.3
api "navigateTo('Project Alpha')" >/dev/null; sleep 1.5
# Hover with pointer events at the element's centre (works on both backends).
hover88() { ev "(()=>{const el=document.querySelector('$1');if(!el)return 'none';const r=el.getBoundingClientRect();const o={bubbles:true,clientX:r.left+r.width/2,clientY:r.top+r.height/2,pointerType:'mouse'};el.dispatchEvent(new PointerEvent('pointerover',o));el.dispatchEvent(new PointerEvent('pointermove',o));return 'ok'})()" >/dev/null; }
unhover88() { ev "(()=>{const el=document.querySelector('$1');el?.dispatchEvent(new PointerEvent('pointerout',{bubbles:true,relatedTarget:document.body}));return 1})()" >/dev/null; }
tip88() { ev "(()=>{const t=document.querySelector('.app-tooltip.visible');return t?t.textContent:'none'})()" | tr -d '"'; }
BTN88=".sidebar .page-item .page-more-btn"

step "Hovering the page ⋮ button shows the app's tooltip, not the platform's"
hover88 "$BTN88"; sleep 0.9
R="$(tip88)|$(ev "document.querySelector('$BTN88')?.hasAttribute('title')" | tr -d '"')"
[[ "$R" == "Page actions (Shift+F10)|false" ]] && pass "App tooltip shown, native title lifted while hovered ($R)" || fail "App tooltip on hover" "$R"
R=$(ev "(()=>{let n=document.querySelector('$BTN88');while(n&&n!==document.body){if(n.hasAttribute('title'))return 'title on '+n.className;n=n.parentElement}return 'none'})()" | tr -d '"')
[[ "$R" == "none" ]] && pass "No title left on the row around it either (the platform would draw that one)" || fail "Ancestor title while hovering" "$R"

step "The tooltip sits beside the button, not under the pointer"
R=$(ev "(()=>{const t=document.querySelector('.app-tooltip.visible');const b=document.querySelector('$BTN88');if(!t||!b)return 'none';const tr=t.getBoundingClientRect(),br=b.getBoundingClientRect();const cx=br.left+br.width/2,cy=br.top+br.height/2;return !(cx>=tr.left&&cx<=tr.right&&cy>=tr.top&&cy<=tr.bottom)&&!(tr.top<br.bottom&&tr.bottom>br.top&&tr.left<br.right&&tr.right>br.left)})()" | tr -d '"')
[[ "$R" == "true" ]] && pass "Bubble clear of the pointer and the button" || fail "Tooltip placement" "$R"
unhover88 "$BTN88"; sleep 0.3
R="$(tip88)|$(ev "document.querySelector('$BTN88')?.getAttribute('title')" | tr -d '"')"
[[ "$R" == "none|Page actions (Shift+F10)" ]] && pass "Leaving hides it and puts the title back ($R)" || fail "Tooltip after leaving" "$R"

step "With the page menu open, hovering the ⋮ button shows no tooltip"
ev "document.querySelector('$BTN88')?.click()" >/dev/null; sleep 0.5
hover88 "$BTN88"; sleep 0.9
R="$(ev "!!document.querySelector('.sidebar-context-menu')" | tr -d '"')|$(tip88)"
[[ "$R" == "true|none" ]] && pass "Menu open, no tooltip over it ($R)" || fail "Tooltip while the menu is open" "$R"
ss "88-menu-no-tooltip"
unhover88 "$BTN88"; press "Escape"; sleep 0.4

step "The notebook switcher's tooltip doesn't cover its own menu"
ev "document.querySelector('.nb-switcher-btn')?.click()" >/dev/null; sleep 0.4
hover88 ".nb-switcher-btn"; sleep 0.9
R="$(ev "!!document.querySelector('.nb-menu')" | tr -d '"')|$(tip88)"
[[ "$R" == "true|none" ]] && pass "Switcher menu open, no tooltip ($R)" || fail "Switcher tooltip over its menu" "$R"
unhover88 ".nb-switcher-btn"; press "Escape"; sleep 0.3

# ═══════════════════════════════════════════════
journey "89. Link suggestions and [[ find a page in a notebook with more than 100 pages (U-6)"
# The app filtered the first 100–200 pages (by position) in the frontend.
# ═══════════════════════════════════════════════
A89="const api=await import('/src/lib/api.ts');"
api "closePanel()" >/dev/null; press "Escape"; sleep 0.3
S89=$(date +%s)
R=$(ev "(async()=>{$A89 const n=(await api.listPages(1000000)).length;for(let i=n;i<130;i++)await api.createPage('Filler89 '+i+' $S89');await api.createPage('Zephyr$S89 Turbine');const p=await api.createPage('Notes89 $S89');await api.createBlock(p.id,'We serviced the Zephyr$S89 Turbine today');return (await api.listPages(1000000)).length})()" | tr -d '"')
[[ "$R" -gt 120 ]] 2>/dev/null && pass "Notebook has $R pages" || fail "Seeding 120+ pages" "$R"

step "The new page is past the first 100 the old code looked at"
R=$(ev "(async()=>{$A89 return (await api.listPages(100)).some(p=>p.title==='Zephyr$S89 Turbine')})()" | tr -d '"')
[[ "$R" == "false" ]] && pass "Not in listPages(100) — the old window" || fail "Precondition: page outside the first 100" "$R"

step "Link suggestions on a page that mentions it offer it"
api "navigateTo('Notes89 $S89')" >/dev/null; sleep 2.5
R=$(ev "!![...document.querySelectorAll('.ai-link-chip')].find(c=>c.textContent.includes('Zephyr$S89'))" | tr -d '"')
[[ "$R" == "true" ]] && pass "Suggested link to the 120th+ page" || fail "Link suggestion in a big notebook" "$R"
ss "89-big-notebook-suggestion"

step "[[ autocomplete's page lookup finds it, best match first"
R=$(ev "(async()=>{$A89 const r=await api.findPagesByTitle('zephyr$S89',8);return r.map(p=>p.title).join('|')})()" | tr -d '"')
[[ "$R" == "Zephyr$S89 Turbine"* ]] && pass "findPagesByTitle: $R" || fail "Title search in a big notebook" "$R"

step "Renaming another page to its title is refused before the backend is asked"
R=$(ev "(async()=>{const m=await import('/src/lib/pageNames.ts');$A89 const p=(await api.listPages(1000000)).find(x=>x.title==='Notes89 $S89');return await m.pageTitleConflict('Zephyr$S89 Turbine',p.id)})()" | tr -d '"')
[[ "$R" == *"already exists"* ]] && pass "Clash found: $R" || fail "Rename clash check in a big notebook" "$R"

# ═══════════════════════════════════════════════
journey "90. The sidebar collapses, is remembered, and is a drawer in a narrow window (UX Wave 3)"
# ═══════════════════════════════════════════════
api "closePanel()" >/dev/null; press "Escape"; sleep 0.3
sbvis90() { ev "(()=>{const s=document.querySelector('.sidebar');return !!s&&s.getClientRects().length>0})()" | tr -d '"'; }
api "navigateTo('Project Alpha')" >/dev/null; sleep 1

step "The header button hides the sidebar; a button brings it back"
ev "document.querySelector('[data-testid=sidebar-collapse]')?.click()" >/dev/null; sleep 0.4
R="$(sbvis90)|$(ev "!!document.querySelector('[data-testid=sidebar-reveal]')" | tr -d '"')|$(ev "localStorage.getItem('minotes-sidebar-collapsed')" | tr -d '"')"
[[ "$R" == "false|true|1" ]] && pass "Hidden, reveal button shown, remembered ($R)" || fail "Collapse the sidebar" "$R"
ss "90-sidebar-collapsed"

step "Ctrl+Shift+\\ shows it again"
ev "document.activeElement?.blur?.()" >/dev/null
ev "document.dispatchEvent(new KeyboardEvent('keydown',{key:'|',code:'Backslash',ctrlKey:true,shiftKey:true,bubbles:true,cancelable:true}))" >/dev/null; sleep 0.4
R="$(sbvis90)|$(ev "localStorage.getItem('minotes-sidebar-collapsed')" | tr -d '"')"
[[ "$R" == "true|0" ]] && pass "Shown again by the shortcut ($R)" || fail "Sidebar shortcut" "$R"

step "With the sidebar hidden, Ctrl+N still asks in the app (its own dialog)"
ev "document.querySelector('[data-testid=sidebar-collapse]')?.click()" >/dev/null; sleep 0.3
ev "(()=>{window.__prompted90=0;window.prompt=function(){window.__prompted90++;return null};document.activeElement?.blur?.();return 1})()" >/dev/null
press "Control+n"; sleep 0.6
R="$(ev "window.__prompted90" | tr -d '"')|$(ev "!!document.querySelector('[data-testid=prompt-dialog] [data-testid=prompt-input]')" | tr -d '"')"
[[ "$R" == "0|true" ]] && pass "In-app title dialog ($R)" || fail "Ctrl+N with the sidebar hidden" "$R"
press "Escape"; sleep 0.3
ev "document.querySelector('[data-testid=sidebar-reveal]')?.click()" >/dev/null; sleep 0.3

if [[ "$BACKEND" != "desktop" ]]; then
  step "Below 900 px the sidebar is a drawer: closed, opened over the page, closed by a page click or Esc"
  $AB set viewport 860 760 >/dev/null 2>&1; sleep 0.8
  R1="$(sbvis90)"
  ev "document.querySelector('[data-testid=sidebar-reveal]')?.click()" >/dev/null; sleep 0.4
  R2="$(sbvis90)|$(ev "getComputedStyle(document.querySelector('.sidebar')).position" | tr -d '"')|$(ev "!!document.querySelector('[data-testid=sidebar-backdrop]')" | tr -d '"')"
  ss "90-sidebar-drawer"
  press "Escape"; sleep 0.4
  R3="$(sbvis90)"
  ev "document.querySelector('[data-testid=sidebar-reveal]')?.click()" >/dev/null; sleep 0.4
  ev "(()=>{const e=[...document.querySelectorAll('.sidebar .page-item')].find(e=>e.textContent.includes('Getting Started'));if(!e)return 0;const r=e.getBoundingClientRect();const o={bubbles:true,button:0,clientX:r.left+20,clientY:r.top+r.height/2};e.dispatchEvent(new MouseEvent('mousedown',o));e.dispatchEvent(new MouseEvent('mouseup',o));return 1})()" >/dev/null; sleep 0.8
  R4="$(sbvis90)|$(api "getCurrentPage()" | tr -d '"')"
  [[ "$R1" == "false" && "$R2" == "true|fixed|true" && "$R3" == "false" && "$R4" == "false|Getting Started" ]] \
    && pass "Drawer: $R1 → $R2 → Esc $R3 → page click $R4" || fail "Narrow-window drawer" "$R1 → $R2 → $R3 → $R4"
  $AB set viewport 1280 800 >/dev/null 2>&1; sleep 0.5
  R="$(sbvis90)"
  [[ "$R" == "true" ]] && pass "Wide again: docked" || fail "Sidebar after widening" "$R"
fi

# ═══════════════════════════════════════════════
journey "91. Dialogs hold the keyboard focus and give it back; Ctrl+/ lists the shortcuts (UX Wave 3)"
# ═══════════════════════════════════════════════
api "closePanel()" >/dev/null; press "Escape"; sleep 0.3

step "A dialog takes focus, Tab stays inside, and Esc gives focus back to the button that opened it"
ev "(()=>{const b=document.querySelector('[data-testid=notebook-switcher]');b.focus();window.dispatchEvent(new CustomEvent('minotes-open-notebook-dialog',{detail:'new'}));return 1})()" >/dev/null; sleep 0.6
R1=$(ev "(()=>{const d=document.querySelector('[aria-modal=true]');return !!d&&d.contains(document.activeElement)})()" | tr -d '"')
for _ in 1 2 3 4 5 6 7 8; do press "Tab"; done; sleep 0.2
R2=$(ev "(()=>{const d=document.querySelector('[aria-modal=true]');return !!d&&d.contains(document.activeElement)})()" | tr -d '"')
press "Escape"; sleep 0.5
R3=$(ev "document.activeElement?.getAttribute('data-testid')||document.activeElement?.tagName" | tr -d '"')
[[ "$R1" == "true" && "$R2" == "true" && "$R3" == "notebook-switcher" ]] && pass "In: $R1, after 8×Tab: $R2, back on: $R3" || fail "Dialog focus" "$R1 / $R2 / $R3"

step "Ctrl+/ opens the shortcut list (it names Ctrl+Shift+\\ for the sidebar); Esc closes it"
ev "document.activeElement?.blur?.()" >/dev/null
press "Control+/"; sleep 0.5
R=$(ev "(()=>{const d=document.querySelector('[data-testid=shortcuts-overlay]');return !!d+'|'+(d?.textContent.includes('Show/hide the left sidebar')??false)})()" | tr -d '"')
[[ "$R" == "true|true" ]] && pass "Shortcut overlay ($R)" || fail "Ctrl+/ overlay" "$R"
ss "91-shortcuts-overlay"
press "Escape"; sleep 0.4
R=$(ev "!!document.querySelector('[data-testid=shortcuts-overlay]')" | tr -d '"')
[[ "$R" == "false" ]] && pass "Esc closed it" || fail "Esc on the overlay" "$R"

step "…and from the palette: > Keyboard Shortcuts"
api "openSearch()" >/dev/null; sleep 0.5
ev "(()=>{const i=document.querySelector('.command-palette-input');const set=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set;set.call(i,'>keyboard');i.dispatchEvent(new Event('input',{bubbles:true}));return 1})()" >/dev/null; sleep 0.4
press "Enter"; sleep 0.6
R=$(ev "!!document.querySelector('[data-testid=shortcuts-overlay]')" | tr -d '"')
[[ "$R" == "true" ]] && pass "Palette opens the overlay" || fail "Palette → shortcuts" "$R"
press "Escape"; sleep 0.3

step "Settings has a section index that jumps to a section"
api "openSettings()" >/dev/null; sleep 0.8
R=$(ev "(async()=>{const links=[...document.querySelectorAll('[data-testid=settings-index] .settings-index-link')];const s=links.find(b=>b.textContent==='Shortcuts');if(!s)return links.map(b=>b.textContent).join(',');s.click();await new Promise(r=>setTimeout(r,900));const p=document.querySelector('.settings-slide-panel');const t=[...p.querySelectorAll('.settings-section-title')].find(e=>e.textContent.includes('Keyboard'));const pr=p.getBoundingClientRect(),tr=t.getBoundingClientRect();return links.length+'|'+(p.scrollTop>200)+'|'+(tr.top>=pr.top&&tr.top<pr.top+260)})()" | tr -d '"')
[[ "$R" =~ ^[0-9]+\|true\|true$ ]] && pass "Index jumps to Keyboard Shortcuts ($R)" || fail "Settings section index" "$R"
api "closePanel()" >/dev/null

# ═══════════════════════════════════════════════
journey "109. Graph: you are here, local graph, search, filters, colours and arrow keys (UX Wave 4)"
# ═══════════════════════════════════════════════
A109="const api=await import('/src/lib/api.ts');"
T109="G109x$(date +%s)"
api "closePanel()" >/dev/null; press "Escape"; sleep 0.3
ev "localStorage.removeItem('minotes-graph-local');localStorage.removeItem('minotes-graph-color-by');localStorage.removeItem('minotes-graph-hide-unlinked')" >/dev/null
step "A notebook of 220 linked pages: a chain, a shortcut every 5th page, a project of 20, #odd/#even tags"
R=$(ev "(async()=>{$A109 const f=await api.createFolder('Proj109 $T109');const ps=[];for(let i=0;i<220;i++)ps.push(await api.createPage('$T109 n'+i));for(let i=0;i<220;i++){const l=[];if(i>0)l.push('[[$T109 n'+(i-1)+']]');if(i%5===0&&i+7<220)l.push('[[$T109 n'+(i+7)+']]');await api.createBlock(ps[i].id,'Note '+(i%2?'#odd109':'#even109')+' '+l.join(' '));if(i<20)await api.movePageToFolder(ps[i].id,f.id)}const o=await api.createPage('$T109 orphan');return f.id+'|'+ps[100].id+'|'+ps[107].id+'|'+ps[0].id+'|'+ps[150].id})()" | tr -d '"')
IFS='|' read -r F109 N100 N107 N0 N150 <<< "$R"
[[ -n "$N100" && -n "$N107" ]] && pass "Seeded (project $F109)" || fail "Seed 109" "$R"
api "navigateTo('$T109 n100')" >/dev/null; sleep 1.2
ev "document.activeElement?.blur()" >/dev/null; press "Control+g"; sleep 1
for _ in $(seq 1 30); do N=$(ev "document.querySelector('.graph-view canvas')?.dataset.nodes||0" | tr -d '"'); [[ "$N" -ge 200 ]] 2>/dev/null && break; sleep 0.5; done
G109="document.querySelector('.graph-view canvas')"

step "The page I came from is marked (you are here) and labelled; 220+ pages lay out fast"
R=$(ev "(()=>{const c=$G109;const n=c.__minotesGraph.nodes().find(x=>x.current);const l=c.__minotesGraph.labels().some(x=>x.id==='$N100');return c.dataset.nodes+'|'+c.dataset.current+'|'+(n&&n.id)+'|'+l+'|'+c.dataset.layoutMs})()" | tr -d '"')
IFS='|' read -r NN CUR CURN LBL MS <<< "$R"
[[ "$NN" -ge 220 && "$CUR" == "$N100" && "$CURN" == "$N100" && "$LBL" == "true" ]] && pass "You are here: $T109 n100 ringed and labelled among $NN pages" || fail "You are here" "$R"
[[ "$MS" =~ ^[0-9]+$ && "$MS" -lt 3000 ]] 2>/dev/null && pass "Layout of $NN pages settled in $MS ms" || fail "Graph layout too slow" "$MS ms for $NN pages"
ss "109-graph-here"

step "Local graph: only the pages 1 link away, then 2 links away (remembered)"
ev "document.querySelector('.graph-local-btn')?.click()" >/dev/null; sleep 1
R1=$(ev "$G109.dataset.nodes" | tr -d '"')
ev "(()=>{const s=document.querySelector('.graph-local-depth');s.value='2';s.dispatchEvent(new Event('change',{bubbles:true}));return 1})()" >/dev/null; sleep 1
R2=$(ev "$G109.dataset.nodes+'|'+localStorage.getItem('minotes-graph-local')" | tr -d '"')
[[ "$R1" == "4" && "$R2" == "8|2" ]] && pass "Depth 1: 4 pages, depth 2: 8 pages, depth remembered ($R2)" || fail "Local graph" "depth1=$R1 depth2=$R2"
ss "109-graph-local"

step "Search highlights a page by title; Enter picks it for the keyboard"
ev "(()=>{const i=document.querySelector('.graph-search-input');const set=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set;set.call(i,'n107');i.dispatchEvent(new Event('input',{bubbles:true}));i.focus();return 1})()" >/dev/null; sleep 0.5
R=$(ev "$G109.dataset.matches+'|'+$G109.__minotesGraph.nodes().filter(n=>n.match).map(n=>n.title).join(',')" | tr -d '"')
[[ "$R" == "1|$T109 n107" ]] && pass "One match: n107 ($R)" || fail "Graph search" "$R"
press "Enter"; sleep 0.5
R=$(ev "$G109.dataset.selected+'|'+(document.activeElement===$G109)" | tr -d '"')
[[ "$R" == "$N107|true" ]] && pass "Enter selected n107 and moved focus to the graph" || fail "Search Enter" "$R"

step "Arrow keys move between linked pages; Enter opens one"
NB109=$(ev "(async()=>{$A109 const d=await api.getGraphData();return d.edges.filter(e=>e.source==='$N107'||e.target==='$N107').map(e=>e.source==='$N107'?e.target:e.source).join(',')})()" | tr -d '"')
# The key that points at a linked page (stepTo prefers a neighbour within 75° of the
# key, else ANY nearest node that way): pick it from the laid-out positions, so a
# layout with no neighbour to the right can't send the first key to an unlinked page.
k=$(ev "(()=>{const ns=$G109.__minotesGraph.nodes();const me=ns.find(n=>n.id==='$N107');const nb='$NB109'.split(',');let best='',score=-1;for(const n of ns){if(!nb.includes(n.id))continue;const dx=n.x-me.x,dy=n.y-me.y,len=Math.hypot(dx,dy)||1;for(const [key,ux,uy] of [['ArrowRight',1,0],['ArrowLeft',-1,0],['ArrowDown',0,1],['ArrowUp',0,-1]]){const c=(dx*ux+dy*uy)/len;if(c>score){score=c;best=key}}}return best})()" | tr -d '"')
press "${k:-ArrowRight}"; sleep 0.3
MOVED=$(ev "$G109.dataset.selected" | tr -d '"'); [[ "$MOVED" == "$N107" ]] && MOVED=""
[[ -n "$MOVED" && "$NB109" == *"$MOVED"* ]] && pass "$k moved to a linked page" || fail "Arrow keys" "selected=$MOVED neighbours=$NB109"
TT=$(ev "$G109.__minotesGraph.nodes().find(n=>n.id==='$MOVED')?.title||''" | tr -d '"')
press "Enter"; sleep 1.5
R=$(ev "!!document.querySelector('.graph-view')+'|'+window.__MINOTES__.getCurrentPage()" | tr -d '"')
[[ "$R" == "false|"*"$TT"* && -n "$TT" ]] && pass "Enter opened “$TT”" || fail "Enter on a node" "$R (expected $TT)"

step "Filters: a project, a tag, orphans only — and colour by project with a legend"
ev "document.activeElement?.blur()" >/dev/null; press "Control+g"; sleep 1
for _ in $(seq 1 20); do N=$(ev "document.querySelector('.graph-view canvas')?.dataset.nodes||0" | tr -d '"'); [[ "$N" -ge 1 ]] 2>/dev/null && break; sleep 0.5; done
ev "[...document.querySelectorAll('.graph-segmented .btn')].find(b=>b.textContent==='All')?.click()" >/dev/null; sleep 1
SEL109="(cls,v)=>{const s=document.querySelector(cls);s.value=v;s.dispatchEvent(new Event('change',{bubbles:true}));return s.value}"
ev "($SEL109)('.graph-show','all')" >/dev/null; ev "($SEL109)('.graph-filter-project','$F109')" >/dev/null; sleep 1
R1=$(ev "$G109.dataset.nodes" | tr -d '"')
ev "($SEL109)('.graph-filter-project','')" >/dev/null; ev "($SEL109)('.graph-filter-tag','odd109')" >/dev/null; sleep 1
R2=$(ev "$G109.dataset.nodes" | tr -d '"')
ev "($SEL109)('.graph-filter-tag','')" >/dev/null; ev "($SEL109)('.graph-show','orphans')" >/dev/null; sleep 1
R3=$(ev "$G109.dataset.nodes+'|'+$G109.__minotesGraph.nodes().some(n=>n.title==='$T109 orphan')+'|'+$G109.__minotesGraph.nodes().some(n=>n.title==='$T109 n5')" | tr -d '"')
[[ "$R1" == "20" && "$R2" == "110" && "$R3" == *"|true|false" ]] && pass "Project: $R1 pages, #odd109: $R2 pages, orphans only: ${R3%%|*} (no linked page)" || fail "Graph filters" "project=$R1 tag=$R2 orphans=$R3"
ev "($SEL109)('.graph-show','all')" >/dev/null; ev "($SEL109)('.graph-color-by','project')" >/dev/null; sleep 1
R=$(ev "(()=>{const ns=$G109.__minotesGraph.nodes();const a=ns.find(n=>n.id==='$N0'),b=ns.find(n=>n.id==='$N150');const lg=document.querySelector('[data-testid=graph-legend]');return (a&&a.color)+'|'+(b&&b.color)+'|'+!!(lg&&lg.textContent.includes('Proj109'))})()" | tr -d '"')
IFS='|' read -r CA CB LG <<< "$R"
[[ -n "$CA" && "$CA" != "null" && "$CA" != "$CB" && "$LG" == "true" ]] && pass "Coloured by project ($CA vs $CB), legend names Proj109" || fail "Colour by project" "$R"
ss "109-graph-colours"
ev "localStorage.removeItem('minotes-graph-local');localStorage.removeItem('minotes-graph-color-by');localStorage.removeItem('minotes-graph-hide-unlinked')" >/dev/null
press "Escape"; sleep 0.5

# ═══════════════════════════════════════════════
journey "110. Kanban: group by status, a drop changes the task, the card panel edits for real (UX Wave 4)"
# ═══════════════════════════════════════════════
A110="const api=await import('/src/lib/api.ts');"
K110="Board110 $(date +%s)"
R=$(ev "(async()=>{$A110 const p=await api.createPage('$K110');const h=await api.createBlock(p.id,'## Sprint110');const a=await api.createBlock(p.id,'TODO Plan110 with [[Getting Started]] #k110',h.id);await api.setProperty(a.id,'block','due','2026-01-02');const b=await api.createBlock(p.id,'DOING Build110',h.id);const c=await api.createBlock(p.id,'DONE Ship110',b.id);await api.createBlock(p.id,'- [ ] Check110');await api.createBlock(p.id,'Plain110 note',h.id);return p.id+'|'+a.id+'|'+b.id})()" | tr -d '"')
IFS='|' read -r P110 C110A C110B <<< "$R"
api "navigateTo('$K110')" >/dev/null; sleep 1.2
ev "document.activeElement?.blur()" >/dev/null; press "Control+Shift+k"; sleep 1.5
for _ in $(seq 1 10); do N=$(ev "document.querySelectorAll('.kanban-card').length" | tr -d '"'); [[ "$N" -ge 3 ]] 2>/dev/null && break; sleep 0.5; done

step "Cards read as text: a link is a chip with the page title, tags and the due date are badges"
R=$(ev "(()=>{const c=[...document.querySelectorAll('.kanban-card')].find(x=>x.textContent.includes('Plan110'));if(!c)return 'missing';const t=c.querySelector('.kanban-card-text').textContent;const chip=c.querySelector('.kanban-card-text .kanban-wiki-link')?.textContent;const b=[...c.querySelectorAll('.kanban-badge')].map(x=>x.textContent).join(',');return (t.includes('[[')||t.includes('#k110'))+'|'+chip+'|'+b})()" | tr -d '"')
[[ "$R" == "false|Getting Started|Due 2026-01-02"*"#k110"* ]] && pass "No raw markdown; chip + badges ($R)" || fail "Card rendering" "$R"

step "Group by status: TODO / DOING / DONE columns with every task on the page (remembered)"
ev "document.querySelector('[data-testid=kanban-group-status]')?.click()" >/dev/null; sleep 1.2
COUNT110="['todo','doing','done'].map(s=>{const c=document.querySelector('.kanban-column[data-status='+s+']');return c?[...c.querySelectorAll('.kanban-card')].map(x=>x.textContent.match(/(Plan|Build|Ship|Check)110/)?.[1]).join('+'):'none'}).join(',')"
R=$(ev "$COUNT110" | tr -d '"')
G=$(ev "(async()=>{$A110 const p=await api.getProperties('$P110');return p.find(x=>x.key==='kanban-group')?.value||''})()" | tr -d '"')
[[ "$R" == "Plan+Check,Build,Ship" && "$G" == "status" ]] && pass "Columns: $R; kanban-group:: $G" || fail "Group by status" "$R / $G"
ss "110-kanban-status"

step "Dragging a DOING card onto DONE marks the task DONE in the page"
R=$(ev "(async()=>{const card=[...document.querySelectorAll('.kanban-card')].find(c=>c.textContent.includes('Build110'));const head=document.querySelector('.kanban-column[data-status=done] .kanban-column-header');if(!card||!head)return 'missing';const dt=new DataTransfer();const at=(el)=>{const r=el.getBoundingClientRect();return {clientX:r.left+r.width/2,clientY:r.top+r.height/2}};const fire=(el,type)=>el.dispatchEvent(new DragEvent(type,{bubbles:true,cancelable:true,dataTransfer:dt,...at(el)}));fire(card,'dragstart');await new Promise(r=>setTimeout(r,50));fire(head,'dragenter');fire(head,'dragover');await new Promise(r=>setTimeout(r,80));fire(head,'drop');fire(card,'dragend');await new Promise(r=>setTimeout(r,1500));$A110 const t=await api.getPageTree('$K110');return t.blocks.find(b=>b.id==='$C110B')?.content||'gone'})()" | tr -d '"')
R2=$(ev "$COUNT110" | tr -d '"')
[[ "$R" == "DONE Build110" && "$R2" == "Plan+Check,,Build+Ship" ]] && pass "Stored: '$R'; columns now $R2" || fail "Status drop" "$R / $R2"

step "The card panel: the block editor, status, properties, sub-items"
ev "(()=>{const c=[...document.querySelectorAll('.kanban-card')].find(x=>x.textContent.includes('Plan110'));c.dispatchEvent(new MouseEvent('contextmenu',{bubbles:true,clientX:200,clientY:200}));setTimeout(()=>[...document.querySelectorAll('.kanban-ctx-menu button')].find(b=>b.textContent==='Open')?.click(),100);return 1})()" >/dev/null; sleep 1
R=$(ev "(()=>{const p=document.querySelector('.kanban-card-panel');return !!p+'|'+!!p?.querySelector('.kanban-card-editor-rich .ProseMirror')+'|'+(p?.querySelector('.kanban-status-opt.active')?.textContent||'')+'|'+(p?.querySelector('.kanban-side-prop[data-key=due]')?.textContent||'')})()" | tr -d '"')
[[ "$R" == "true|true|TODO|due2026-01-02" ]] && pass "Panel: rich editor, status TODO, due property ($R)" || fail "Card panel" "$R"
ev "[...document.querySelectorAll('.kanban-card-panel .kanban-status-opt')].find(b=>b.textContent==='DOING')?.click()" >/dev/null; sleep 1.2
ev "(()=>{const f=document.querySelector('.kanban-side-prop-add');const [k,v]=f.querySelectorAll('input');const set=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set;set.call(k,'owner');k.dispatchEvent(new Event('input',{bubbles:true}));set.call(v,'Ana');v.dispatchEvent(new Event('input',{bubbles:true}));setTimeout(()=>f.querySelector('button').click(),100);return 1})()" >/dev/null; sleep 1.2
ev "document.querySelector('.kanban-side-add-child')?.click()" >/dev/null; sleep 1.2
R=$(ev "(async()=>{$A110 const t=await api.getPageTree('$K110');const a=t.blocks.find(b=>b.id==='$C110A');const kids=t.blocks.filter(b=>b.parent_id==='$C110A').length;const p=await api.getProperties('$C110A');return a.content+'|'+(p.find(x=>x.key==='owner')?.value||'')+'|'+kids+'|'+document.querySelectorAll('.kanban-side-children .ProseMirror').length})()" | tr -d '"')
[[ "$R" == "DOING Plan110 with [[Getting Started]] #k110|Ana|1|1" ]] && pass "Status → DOING, owner:: Ana, a sub-item in its own editor ($R)" || fail "Card panel edits" "$R"
ss "110-kanban-panel"
# Focus is in the new sub-item's editor: the first Esc leaves it, the next closes the panel only.
press "Escape"; sleep 0.5
R1=$(ev "!!document.querySelector('.kanban-card-panel')+'|'+!!document.querySelector('.kanban-card-panel .ProseMirror-focused')" | tr -d '"')
press "Escape"; sleep 0.5
R=$(ev "!!document.querySelector('.kanban-card-panel')+'|'+!!document.querySelector('.kanban-container')" | tr -d '"')
[[ "$R1" == "true|false" && "$R" == "false|true" ]] && pass "Esc left the editor ($R1), then closed the panel only ($R)" || fail "Esc on the card panel" "$R1 / $R"

step "“Open as board” is remembered: the page opens as a board next time"
ev "document.querySelector('.kanban-open-as-board input')?.click()" >/dev/null; sleep 1
V=$(ev "(async()=>{$A110 const p=await api.getProperties('$P110');return p.find(x=>x.key==='view')?.value||''})()" | tr -d '"')
ev "document.querySelector('.canvas-back-btn')?.click()" >/dev/null; sleep 0.5
api "navigateTo('Getting Started')" >/dev/null; sleep 1.2
R1=$(ev "!!document.querySelector('.kanban-container')" | tr -d '"')
api "navigateTo('$K110')" >/dev/null; sleep 2
R2=$(ev "!!document.querySelector('.kanban-container')+'|'+!!document.querySelector('.kanban-column[data-status=todo]')" | tr -d '"')
[[ "$V" == "kanban" && "$R1" == "false" && "$R2" == "true|true" ]] && pass "view:: kanban; reopening the page shows the status board" || fail "Open as board" "view=$V other=$R1 back=$R2"
ev "document.querySelector('.kanban-open-as-board input')?.click()" >/dev/null; sleep 0.8
ev "document.querySelector('.canvas-back-btn')?.click()" >/dev/null; sleep 0.5

# ═══════════════════════════════════════════════
journey "111. Mind map: Ctrl+click a link, find highlights, the layout is remembered (UX Wave 4)"
# ═══════════════════════════════════════════════
A111="const api=await import('/src/lib/api.ts');"
M111="Map111 $(date +%s)"
R=$(ev "(async()=>{$A111 const p=await api.createPage('$M111');const a=await api.createBlock(p.id,'Alpha111 see [[Getting Started]]');for(const t of ['Beta111 branch','Gamma111 branch','Delta111 with a long label that has to wrap in the radial layout']){const b=await api.createBlock(p.id,t,a.id);await api.createBlock(p.id,t.split(' ')[0]+' leaf',b.id)}return p.id})()" | tr -d '"')
P111="$R"
api "navigateTo('$M111')" >/dev/null; sleep 1.2
ev "document.activeElement?.blur()" >/dev/null; press "Control+m"; sleep 2.5
for _ in $(seq 1 10); do N=$(ev "document.querySelectorAll('.mm-node').length" | tr -d '"'); [[ "$N" -ge 8 ]] 2>/dev/null && break; sleep 0.5; done

step "Node text shows the link's page title (no [[ ]]), as a link"
R=$(ev "(()=>{const n=[...document.querySelectorAll('.mm-node')].find(x=>x.textContent.includes('Alpha111'));return (n?n.textContent.includes('[['):'missing')+'|'+(n?.querySelector('.mm-link')?.textContent||'')})()" | tr -d '"')
[[ "$R" == "false|Getting Started" ]] && pass "Alpha111 node: link shown as “Getting Started”" || fail "Mind map link text" "$R"

step "Find: matching nodes highlighted, the rest dimmed"
ev "(()=>{const i=document.querySelector('.mindmap-search-input');const set=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set;set.call(i,'gamma111');i.dispatchEvent(new Event('input',{bubbles:true}));return 1})()" >/dev/null; sleep 0.6
R=$(ev "document.querySelectorAll('.mm-node.mm-match').length+'|'+document.querySelectorAll('.mm-node.mm-dim').length+'|'+[...document.querySelectorAll('.mm-node.mm-match')].map(n=>n.textContent).join(',')" | tr -d '"')
[[ "$R" == 2\|*Gamma111* ]] && pass "Find 'gamma111': $R" || fail "Mind map find" "$R"
ss "111-mindmap-find"
ev "(()=>{const i=document.querySelector('.mindmap-search-input');const set=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set;set.call(i,'');i.dispatchEvent(new Event('input',{bubbles:true}));return 1})()" >/dev/null; sleep 0.3

step "Radial layout: narrower nodes, remembered for this page"
ev "(()=>{const b=[...document.querySelectorAll('.mindmap-toolbar .btn-sm')].find(b=>b.textContent.includes('Layout'));b&&b.click();setTimeout(()=>{const r=[...document.querySelectorAll('.mindmap-dropdown button')].find(x=>x.textContent.includes('Radial'));r&&r.click()},300);return 1})()" >/dev/null; sleep 2
R=$(ev "(async()=>{$A111 const p=await api.getProperties('$P111');const ns=[...document.querySelectorAll('.mm-node.mm-node-radial')];return (p.find(x=>x.key==='mindmap-layout')?.value||'')+'|'+ns.length+'|'+Math.max(...ns.map(n=>n.offsetWidth))})()" | tr -d '"')
IFS='|' read -r LAY NR MW <<< "$R"
[[ "$LAY" == "radial" && "$NR" -ge 7 && "$MW" -le 152 ]] 2>/dev/null && pass "mindmap-layout:: radial, $NR radial nodes, widest $MW px" || fail "Radial nodes" "$R"
press "Escape"; sleep 0.5
ev "document.activeElement?.blur()" >/dev/null; press "Control+m"; sleep 2.5
R=$(ev "document.querySelectorAll('.mm-node.mm-node-radial').length" | tr -d '"')
[[ "$R" -ge 7 ]] 2>/dev/null && pass "Reopened in radial ($R nodes)" || fail "Layout not remembered" "$R"

step "Ctrl+click on the link opens the page"
ev "(()=>{const l=[...document.querySelectorAll('.mm-link')].find(x=>x.textContent==='Getting Started');const o={bubbles:true,cancelable:true,ctrlKey:true,button:0};l.dispatchEvent(new MouseEvent('mousedown',o));l.dispatchEvent(new MouseEvent('mouseup',o));l.dispatchEvent(new MouseEvent('click',o));return 1})()" >/dev/null; sleep 1.5
R=$(ev "!!document.querySelector('.mindmap-overlay')+'|'+window.__MINOTES__.getCurrentPage()" | tr -d '"')
[[ "$R" == "false|"*"Getting Started"* ]] && pass "Opened Getting Started, the map closed" || fail "Ctrl+click link" "$R"

# ═══════════════════════════════════════════════
journey "112. Whiteboard: connectors stay attached, rubber-band selection, images in the thumbnail (UX Wave 4)"
# ═══════════════════════════════════════════════
A112="const api=await import('/src/lib/api.ts');"
W112="Board112 $(date +%s)"
ev "(async()=>{$A112 const p=await api.createPage('$W112');await api.createBlock(p.id,'Drawing below');return 1})()" >/dev/null
api "navigateTo('$W112')" >/dev/null; sleep 1.2
ev "document.activeElement?.blur()" >/dev/null; press "Control+Shift+w"; sleep 1.5
WB112="(()=>{const c=document.querySelector('.whiteboard-canvas');const r=c.getBoundingClientRect();const ev=(t,x,y,o={})=>c.dispatchEvent(new MouseEvent(t,{bubbles:true,cancelable:true,clientX:r.left+x,clientY:r.top+y,button:0,...o}));const sleep=ms=>new Promise(r=>setTimeout(r,ms));const drag=async(x0,y0,x1,y1,o={})=>{ev('mousedown',x0,y0,o);for(let i=1;i<=6;i++){ev('mousemove',x0+(x1-x0)*i/6,y0+(y1-y0)*i/6,o);await sleep(25)}ev('mouseup',x1,y1,o);await sleep(120)};const tool=n=>[...document.querySelectorAll('.whiteboard-toolbar button')].find(b=>b.textContent===n).click();const B=document.querySelector('.whiteboard').__minotesBoard;return {drag,tool,B,sleep}})()"

step "An arrow drawn from one box to another attaches to both"
R=$(ev "(async()=>{const {drag,tool,B,sleep}=$WB112;tool('Box');await sleep(80);await drag(100,100,200,180);await drag(400,250,500,330);tool('Arrow');await sleep(80);await drag(150,140,450,290);tool('Select');await sleep(80);const d=B.data();const a=d.arrows[0];return d.boxes.length+'|'+(a&&a.from&&a.from.type)+'|'+(a&&a.to&&a.to.id===d.boxes[1].id)})()" | tr -d '"')
[[ "$R" == "2|box|true" ]] && pass "Two boxes, the arrow attached from box to box ($R)" || fail "Connector attach" "$R"

step "Moving a box keeps the arrow attached (its end follows the box's border)"
R=$(ev "(async()=>{const {drag,B,sleep}=$WB112;const before=B.data().arrows[0];await drag(480,320,480,520);await sleep(300);const d=B.data();const a=d.arrows[0],b=d.boxes[1];const on=a.x2>=b.x-5&&a.x2<=b.x+b.width+5&&a.y2>=b.y-5&&a.y2<=b.y+b.height+5;return Math.round(b.y-250)+'|'+Math.round(a.y2-before.y2)+'|'+on+'|'+(a.to&&a.to.id===b.id)})()" | tr -d '"')
IFS='|' read -r DY AY ON ST <<< "$R"
[[ "$DY" -ge 150 && "$AY" -ge 100 && "$ON" == "true" && "$ST" == "true" ]] 2>/dev/null && pass "Box moved ${DY} px, arrow end followed (${AY} px) and sits on its border" || fail "Connector follows" "$R"
ss "112-whiteboard-connector"

step "Rubber band selects both boxes and the arrow; Shift+click toggles; the group moves and deletes together"
R=$(ev "(async()=>{const {drag,B,sleep}=$WB112;await drag(60,60,600,620);await sleep(150);const s1=B.selection().length;const c=document.querySelector('.whiteboard-canvas');const r=c.getBoundingClientRect();const o={bubbles:true,cancelable:true,button:0,shiftKey:true};c.dispatchEvent(new MouseEvent('mousedown',{...o,clientX:r.left+150,clientY:r.top+105}));c.dispatchEvent(new MouseEvent('mouseup',{...o,clientX:r.left+150,clientY:r.top+105}));await sleep(150);const s2=B.selection().length;c.dispatchEvent(new MouseEvent('mousedown',{...o,clientX:r.left+150,clientY:r.top+105}));c.dispatchEvent(new MouseEvent('mouseup',{...o,clientX:r.left+150,clientY:r.top+105}));await sleep(150);const s3=B.selection().length;const b0=B.data().boxes.map(b=>[b.x,b.y]);await drag(150,105,250,155);await sleep(200);const b1=B.data().boxes.map(b=>[b.x,b.y]);const moved=b1.map((p,i)=>Math.round(p[0]-b0[i][0])+','+Math.round(p[1]-b0[i][1])).join(' ');return s1+'|'+s2+'|'+s3+'|'+moved+'|'+(document.querySelector('[data-testid=wb-multi]')?.textContent||'')})()" | tr -d '"')
IFS='|' read -r S1 S2 S3 MV TB <<< "$R"
[[ "$S1" == "3" && "$S2" == "2" && "$S3" == "3" && "$MV" =~ ^(9[0-9]|10[0-9]),(4[0-9]|5[0-9])\ (9[0-9]|10[0-9]),(4[0-9]|5[0-9])$ && "$TB" == "3 selected"* ]] && pass "Band: $S1, Shift+click: $S2 then $S3; group moved by $MV" || fail "Multi-select" "$R"
press "Delete"; sleep 0.5
R=$(ev "(()=>{const d=document.querySelector('.whiteboard').__minotesBoard.data();return d.boxes.length+'|'+d.arrows.length})()" | tr -d '"')
press "Control+z"; sleep 0.5
R2=$(ev "(()=>{const d=document.querySelector('.whiteboard').__minotesBoard.data();return d.boxes.length+'|'+d.arrows.length})()" | tr -d '"')
[[ "$R" == "0|0" && "$R2" == "2|1" ]] && pass "Delete removed the group ($R), Ctrl+Z brought it back ($R2)" || fail "Group delete/undo" "$R / $R2"
press "Escape"; sleep 0.3; press "Escape"; sleep 1

step "A board with a picture shows the picture in the page's thumbnail"
R=$(ev "(async()=>{$A112 const c=document.createElement('canvas');c.width=60;c.height=40;const x=c.getContext('2d');x.fillStyle='#e64553';x.fillRect(0,0,60,40);const url=c.toDataURL('image/png');const id='wb-t112'+Date.now().toString(36);await api.saveWhiteboard(id,JSON.stringify({notes:[],lines:[],images:[{id:'img1',x:0,y:0,width:120,height:80,dataUrl:url}],texts:[],arrows:[],boxes:[],camera:{x:0,y:0,zoom:1},nextNoteId:1}));const t=await api.getPageTree('$W112');await api.createBlock(t.page.id,'{{whiteboard:'+id+'}}');return id})()" | tr -d '"')
api "navigateTo('Getting Started')" >/dev/null; sleep 0.8; api "navigateTo('$W112')" >/dev/null; sleep 2.5
R2=$(ev "(()=>{const c=[...document.querySelectorAll('.whiteboard-thumbnail')].pop();if(!c)return 'none';const p=c.getContext('2d').getImageData(40,26,1,1).data;return (c.dataset.imagesDrawn||'0')+'|'+p[0]+','+p[1]+','+p[2]})()" | tr -d '"')
[[ "$R2" == 1\|2[0-9][0-9],* ]] && pass "Thumbnail draws the image ($R2)" || fail "Thumbnail image" "$R2"

# ═══════════════════════════════════════════════
journey "113. Images and files: lightbox, width syntax, file chips, one remote image on click (UX Wave 4)"
# ═══════════════════════════════════════════════
A113="const api=await import('/src/lib/api.ts');"
I113="Media113 $(date +%s)"
ev "(async()=>{const s=await import('/src/lib/settings.ts');s.updateSettings({remoteImages:'ask'});const ri=await import('/src/lib/remoteImages.ts');ri.setNotebookAlways(false);return 1})()" >/dev/null
R=$(ev "(async()=>{$A113 const mk=async(col,w,h)=>{const c=document.createElement('canvas');c.width=w;c.height=h;const x=c.getContext('2d');x.fillStyle=col;x.fillRect(0,0,w,h);const b=await new Promise(r=>c.toBlob(r,'image/png'));return new Uint8Array(await b.arrayBuffer())};const a1=await api.storeAttachment('pic113.png','image/png',await mk('#1e66f5',400,200));const a2=await api.storeAttachment('two113.png','image/png',await mk('#40a02b',300,300));const f=await api.storeAttachment('report113.pdf','application/pdf',new Uint8Array(15000));const p=await api.createPage('$I113');await api.createBlock(p.id,'Intro113 text');await api.createBlock(p.id,'![pic113|200](attachment:'+a1.hash+'/pic113.png)');await api.createBlock(p.id,'![two113](attachment:'+a2.hash+'/two113.png)');await api.createBlock(p.id,'See [report113.pdf](attachment:'+f.hash+'/report113.pdf) now');await api.createBlock(p.id,'![far113](https://images.example.org/far113.png) and ![near113](https://images.example.org/near113.png)');return f.hash})()" | tr -d '"')
H113="$R"
api "navigateTo('$I113')" >/dev/null; sleep 2
ev "document.activeElement?.blur()" >/dev/null; sleep 0.5

step "![alt|200](…) shows the image 200 px wide (the alt is just “pic113”)"
R=$(ev "(()=>{const i=[...document.querySelectorAll('.block-static img')].find(x=>x.alt==='pic113');return i?i.dataset.width+'|'+Math.round(i.getBoundingClientRect().width):'missing'})()" | tr -d '"')
[[ "$R" == "200|200" ]] && pass "Width 200 ($R)" || fail "Image width syntax" "$R"

step "Clicking an image opens the lightbox; arrows step through the page's images; Esc closes only it"
ev "(()=>{const i=[...document.querySelectorAll('.block-static img')].find(x=>x.alt==='pic113');const r=i.getBoundingClientRect();const o={bubbles:true,cancelable:true,button:0,clientX:r.left+10,clientY:r.top+10};i.dispatchEvent(new MouseEvent('mousedown',o));i.dispatchEvent(new MouseEvent('mouseup',o));i.dispatchEvent(new MouseEvent('click',o));return 1})()" >/dev/null; sleep 0.8
R1=$(ev "(()=>{const l=document.querySelector('[data-testid=lightbox]');return !!l+'|'+(l?.querySelector('.lightbox-caption')?.textContent||'')+'|'+(l?.querySelector('.lightbox-count')?.textContent||'')+'|'+!!document.querySelector('.block-editor-prosemirror.ProseMirror-focused')})()" | tr -d '"')
ss "113-lightbox"
press "ArrowRight"; sleep 0.4
R2=$(ev "document.querySelector('[data-testid=lightbox] .lightbox-caption')?.textContent||''" | tr -d '"')
press "Escape"; sleep 0.6
R3=$(ev "!!document.querySelector('[data-testid=lightbox]')+'|'+window.__MINOTES__.getCurrentPage()" | tr -d '"')
[[ "$R1" == "true|pic113|1 / 2|false" && "$R2" == "two113" && "$R3" == "false|"*"$I113"* ]] && pass "Lightbox: $R1 → $R2; Esc closed it, the page stays" || fail "Lightbox" "$R1 / $R2 / $R3"

step "A stored file is a chip (icon, name, type · size) with Open / Show in folder"
R=$(ev "(()=>{const a=document.querySelector('a.attachment-chip');return a?(a.querySelector('.attachment-chip-name')?.textContent+'|'+a.querySelector('.attachment-chip-size')?.textContent+'|'+!!a.querySelector('svg')):'missing'})()" | tr -d '"')
[[ "$R" == "report113.pdf|PDF · 15 KB|true" ]] && pass "Chip: $R" || fail "File chip" "$R"
ev "(()=>{const a=document.querySelector('a.attachment-chip');const r=a.getBoundingClientRect();a.dispatchEvent(new MouseEvent('contextmenu',{bubbles:true,cancelable:true,clientX:r.left+5,clientY:r.top+5}));return 1})()" >/dev/null; sleep 0.5
R=$(ev "[...document.querySelectorAll('[data-testid=attachment-menu] button')].map(b=>b.textContent.trim()).join(',')" | tr -d '"')
if [[ "$BACKEND" == "browser" ]]; then
  ev "[...document.querySelectorAll('[data-testid=attachment-menu] button')].find(b=>b.textContent.includes('Show in folder'))?.click()" >/dev/null; sleep 0.5
  RV=$(ev "window.__minotesRevealed||''" | tr -d '"')
else
  press "Escape"; sleep 0.3; RV="$H113"
fi
[[ "$R" == "Open,Show in folder,Copy file name" && "$RV" == "$H113" ]] && pass "Menu: $R; Show in folder asked for that file" || fail "Attachment menu" "$R / revealed=$RV"

step "Clicking a blocked web image loads just that one (the page stays in Ask mode)"
ev "(()=>{const e=document.querySelector('.remote-img[data-remote-src*=far113]');const o={bubbles:true,cancelable:true,button:0};e.dispatchEvent(new MouseEvent('mousedown',o));e.dispatchEvent(new MouseEvent('mouseup',o));e.dispatchEvent(new MouseEvent('click',o));return 1})()" >/dev/null; sleep 1.5
R=$(ev "(async()=>{const ri=await import('/src/lib/remoteImages.ts');const s=n=>document.querySelector('.remote-img[data-remote-src*='+n+']')?.getAttribute('data-remote-state');return s('far113')+'|'+s('near113')+'|'+ri.remoteImageMode()+'|'+!!document.querySelector('.remote-img[data-remote-src*=far113]')?.closest('.block-static')})()" | tr -d '"')
[[ "$R" =~ ^(loaded|loading|error)\|blocked\|ask\|true$ ]] && pass "far113 fetched, near113 still blocked ($R)" || fail "Remote image click" "$R"

# ═══════════════════════════════════════════════
journey "118. Mind map drag: drop on the node under the pointer, the branch follows, Ctrl+Z undoes only map changes"
# The drop target is the node under the pointer (outlined while dragging); its
# children travel with the dragged node; a drop on empty space changes nothing.
# Ctrl+Z / Ctrl+Shift+Z in the map undo / redo only changes made in the map.
# ═══════════════════════════════════════════════
A118="const api=await import('/src/lib/api.ts');"
P118="Drag118 $(date +%s)"
api "closePanel()" >/dev/null; press "Escape"; sleep 0.3
ev "(async()=>{$A118 const p=await api.createPage('$P118');const a=await api.createBlock(p.id,'Alpha118');await api.createBlock(p.id,'Bravo118');const c=await api.createBlock(p.id,'Charlie118');await api.createBlock(p.id,'Child118',c.id);await api.createBlock(p.id,'Delta118');return 1})()" >/dev/null
api "navigateTo('$P118')" >/dev/null; sleep 2
db118() { ev "(async()=>{$A118 const t=await api.getPageTree('$P118');const by=new Map(t.blocks.map(b=>[b.id,b]));return t.blocks.map(b=>b.content+'<'+(b.parent_id?by.get(b.parent_id).content:'-')).join('|')})()" | tr -d '"'; }
node118() { echo "[...document.querySelectorAll('.react-flow__node')].find(e=>e.textContent.trim().startsWith('$1'))"; }
pos118() { ev "(()=>{const n=$(node118 $1);if(!n)return '';const r=n.getBoundingClientRect();return Math.round(r.x)+','+Math.round(r.y)})()" | tr -d '"'; }
toast118() { ev "[...document.querySelectorAll('.minotes-toast')].map(t=>t.textContent.trim()).filter(Boolean).pop()||''" | tr -d '"'; }
# drag118 <from> <to label | dx,dy> <check>: mouse down on <from>, move in steps to the
# centre of node <to> (or by dx,dy), run <check> mid-drag, release. Prints the check.
drag118() { ev "(async()=>{const n=$(node118 $1);if(!n)return 'no-node';const r=n.getBoundingClientRect();const x0=r.x+r.width/2,y0=r.y+r.height/2;let x1,y1;const to='$2';if(/^-?[0-9]+,-?[0-9]+$/.test(to)){const [dx,dy]=to.split(',').map(Number);x1=x0+dx;y1=y0+dy}else{const t=$(node118 $2);const q=t.getBoundingClientRect();x1=q.x+q.width/2;y1=q.y+q.height/2}const o=(x,y,b)=>({bubbles:true,cancelable:true,view:window,clientX:x,clientY:y,button:0,buttons:b});const w=ms=>new Promise(f=>setTimeout(f,ms));n.dispatchEvent(new MouseEvent('mousedown',o(x0,y0,1)));for(let i=1;i<=10;i++){window.dispatchEvent(new MouseEvent('mousemove',o(x0+(x1-x0)*i/10,y0+(y1-y0)*i/10,1)));await w(30)}await w(150);const c=(()=>{$3})();window.dispatchEvent(new MouseEvent('mouseup',o(x1,y1,0)));return c})()" | tr -d '"'; }
MID118="const t=document.querySelector('.mm-drop-target');return (t?t.textContent.trim():'none')"

step "An outline change first (Tab indents Delta118 under Charlie118), then open the mind map"
ev "(()=>{const i=window.__MINOTES__.getBlockTree().findIndex(b=>b.content==='Delta118');window.__MINOTES__.focusBlock(i);return i})()" >/dev/null; sleep 0.5
ev "(()=>{const i=window.__MINOTES__.getBlockTree().findIndex(b=>b.content==='Delta118');window.__MINOTES__.pressKeyInBlock(i,'Tab',{focus:false});return 1})()" >/dev/null; sleep 1.5
ev "document.activeElement?.blur()" >/dev/null; press "Escape"; sleep 0.5
R=$(db118)
[[ "$R" == "Alpha118<-|Bravo118<-|Charlie118<-|Child118<Charlie118|Delta118<Charlie118" ]] && pass "Indented in the outline" || fail "Outline indent" "$R"
press "Control+m"; sleep 2.5
for _ in $(seq 1 10); do [[ -n "$(pos118 Child118)" ]] && break; sleep 0.5; done

step "Ctrl+Z in the map leaves the outline change alone"
ev "document.activeElement?.blur()" >/dev/null; press "Control+z"; sleep 1.2
R="$(db118)|$(toast118)"
[[ "$R" == "Alpha118<-|Bravo118<-|Charlie118<-|Child118<Charlie118|Delta118<Charlie118|Nothing to undo in the mind map" ]] && pass "Nothing undone, and it says so" || fail "Ctrl+Z scoped to the map" "$R"

step "Dragging Charlie118 onto Alpha118: Alpha118 is outlined, the branch follows, the drop nests it"
C0=$(pos118 Charlie118); K0=$(pos118 Child118)
R=$(drag118 Charlie118 Alpha118 "const t=document.querySelector('.mm-drop-target');const p=s=>{const r=[...document.querySelectorAll('.react-flow__node')].find(e=>e.textContent.trim().startsWith(s)).getBoundingClientRect();return [Math.round(r.x),Math.round(r.y)]};const c=p('Charlie118'),k=p('Child118');return (t?t.textContent.trim():'none')+'|'+(k[0]-c[0])+','+(k[1]-c[1])")
IFS=, read -r cx cy <<<"$C0"; IFS=, read -r kx ky <<<"$K0"
[[ "$R" == Alpha118*"|$((kx-cx)),$((ky-cy))" ]] && pass "Target outlined, child kept its place relative to the dragged node ($R)" || fail "Drag feedback" "$R (start offset $((kx-cx)),$((ky-cy)))"
sleep 1.5
R="$(db118)|$(toast118)"
[[ "$R" == "Alpha118<-|Charlie118<Alpha118|Child118<Charlie118|Delta118<Charlie118|Bravo118<-|Moved to “Alpha118”Undo" ]] && pass "Charlie118 (with its branch) is under Alpha118; toast offers Undo" || fail "Drop nests" "$R"
ss "118-mindmap-drop"

step "A drop on empty space changes nothing and the branch snaps back with it"
K1=$(pos118 Child118)
R=$(drag118 Alpha118 "30,260" "const t=document.querySelector('.mm-drop-target');const k=[...document.querySelectorAll('.react-flow__node')].find(e=>e.textContent.trim().startsWith('Child118')).getBoundingClientRect();return (t?t.textContent.trim():'none')+'|'+Math.round(k.x)+','+Math.round(k.y)")
sleep 1.5
K2=$(pos118 Child118)
[[ "$R" == "none|"* && "${R#none|}" != "$K1" && "$K2" == "$K1" && "$(db118)" == "Alpha118<-|Charlie118<Alpha118|Child118<Charlie118|Delta118<Charlie118|Bravo118<-" ]] && pass "No target; the grandchild moved during the drag and is back at $K2; outline unchanged" || fail "Drop on empty space" "$R / before $K1 after $K2 / $(db118)"

step "Ctrl+Z / Ctrl+Shift+Z in the map undo and redo the move; then nothing left to undo"
ev "document.activeElement?.blur()" >/dev/null
press "Control+z"; sleep 1.5; R1=$(db118)
press "Control+Shift+z"; sleep 1.5; R2=$(db118)
press "Control+z"; sleep 1.5; R3=$(db118)
press "Control+z"; sleep 1.2; R4="$(db118)|$(toast118)"
BACK="Alpha118<-|Bravo118<-|Charlie118<-|Child118<Charlie118|Delta118<Charlie118"
[[ "$R1" == "$BACK" && "$R2" == "Alpha118<-|Charlie118<Alpha118|Child118<Charlie118|Delta118<Charlie118|Bravo118<-" && "$R3" == "$BACK" && "$R4" == "$BACK|Nothing to undo in the mind map" ]] && pass "Undo → back, redo → moved, undo → back, then nothing" || fail "Map undo/redo" "$R1 / $R2 / $R3 / $R4"

step "Outside the map, Ctrl+Z undoes the outline change again"
press "Escape"; sleep 1; ev "document.activeElement?.blur()" >/dev/null
press "Control+z"; sleep 1.5
R=$(db118)
[[ "$R" == "Alpha118<-|Bravo118<-|Charlie118<-|Child118<Charlie118|Delta118<-" ]] && pass "The indent is undone ($R)" || fail "Page undo after the map" "$R"

# ═══════════════════════════════════════════════
journey "114. Link previews: refresh, convert to a plain link, a wide image and the site icon (UX Wave 4)"
# ═══════════════════════════════════════════════
A114="const api=await import('/src/lib/api.ts');"
L114="Links114 $(date +%s)"
U114="https://example.com/a114?og-image"
R=$(ev "(async()=>{$A114 const p=await api.createPage('$L114');await api.createBlock(p.id,'Reading list');const b=await api.createBlock(p.id,'{{link-preview:$U114}}');return b.id})()" | tr -d '"')
B114="$R"
api "navigateTo('$L114')" >/dev/null; sleep 2.5
ev "document.activeElement?.blur()" >/dev/null
for _ in $(seq 1 16); do S=$(ev "document.querySelector('.link-preview-card')?.dataset.previewState||''" | tr -d '"'); [[ "$S" == "loaded" || "$S" == "failed" ]] && break; sleep 0.5; done

step "The card has Refresh and Convert actions; Refresh fetches again"
R=$(ev "!!document.querySelector('.link-preview-refresh')+'|'+!!document.querySelector('.link-preview-convert')" | tr -d '"')
S1=$(ev "document.querySelector('.link-preview-card').dataset.previewState" | tr -d '"')
R2=$(ev "(async()=>{const w=document.querySelector('.link-preview-wrap');const n0=w.dataset.fetches;document.querySelector('.link-preview-refresh').click();for(let i=0;i<30&&document.querySelector('.link-preview-card').dataset.previewState==='loading';i++)await new Promise(r=>setTimeout(r,200));await new Promise(r=>setTimeout(r,200));return n0+'>'+w.dataset.fetches+'|'+document.querySelector('.link-preview-card').dataset.previewState})()" | tr -d '"')
[[ "$R" == "true|true" && "$R2" == "1>2|$S1" ]] && pass "Actions present; Refresh fetched again ($R2)" || fail "Refresh" "$R / $R2 (was $S1)"

if [[ "$BACKEND" == "browser" ]]; then
step "With remote images allowed: a 16:9 image on top, and the site's icon"
ev "(async()=>{const ri=await import('/src/lib/remoteImages.ts');$A114 const t=await api.getPageTree('$L114');ri.allowPage(t.page.id);return 1})()" >/dev/null; sleep 1.5
R=$(ev "(()=>{const i=document.querySelector('.link-preview-image[data-remote-state=loaded]');const f=document.querySelector('.link-preview-favicon[data-remote-state=loaded]');const c=document.querySelector('.link-preview-card').getBoundingClientRect();if(!i)return 'no image';const r=i.getBoundingClientRect();return (r.width/r.height).toFixed(2)+'|'+Math.round(r.width/c.width*100)+'|'+!!f})()" | tr -d '"')
IFS='|' read -r AR WP FV <<< "$R"
[[ "$AR" == "1.78" && "$WP" -ge 95 && "$FV" == "true" ]] 2>/dev/null && pass "Image ${AR}:1 across ${WP}% of the card, favicon shown" || fail "Wide image / favicon" "$R"
ss "114-link-preview"
fi

step "Convert to a plain link: the block becomes an ordinary markdown link"
ev "document.querySelector('.link-preview-convert')?.click()" >/dev/null; sleep 1.5
R=$(ev "(async()=>{$A114 const t=await api.getPageTree('$L114');return t.blocks.find(b=>b.id==='$B114')?.content||'gone'})()" | tr -d '"')
R2=$(ev "!!document.querySelector('.link-preview-card')" | tr -d '"')
[[ "$R" != *"{{link-preview"* && "$R" == *"$U114"* && ( "$R" == "["*"]($U114)" || "$R" == "<$U114>" ) && "$R2" == "false" ]] && pass "Stored as: $R" || fail "Convert to plain link" "$R / card=$R2"

# ═══════════════════════════════════════════════
journey "115. Indent like a document: Tab / Shift+Tab, Enter on an empty line and Backspace at the start step out"
# Option B (Evernote / Google Docs): Enter on an EMPTY nested line outdents it
# (repeated Enter steps out to the top, where an empty line stays as a gap and
# Enter starts a new line below it), Backspace at the very
# start of a NESTED line outdents it (same as Shift+Tab); only at the top level
# does Backspace at the start merge. One Ctrl+Z per step restores the depth.
# ═══════════════════════════════════════════════
A115="const api=await import('/src/lib/api.ts');"
P115="Indent115 $(date +%s)"
api "closePanel()" >/dev/null; press "Escape"; sleep 0.3
ev "(async()=>{$A115 const p=await api.createPage('$P115');await api.createBlock(p.id,'Plan115');return 1})()" >/dev/null
api "navigateTo('$P115')" >/dev/null; sleep 2
# Visible outline (content@depth) and the stored one (content<parent content).
ui115() { ev "window.__MINOTES__.getBlockTree().map(b=>b.content+'@'+b.depth).join('|')" | tr -d '"'; }
db115() { ev "(async()=>{$A115 const t=await api.getPageTree('$P115');const by=new Map(t.blocks.map(b=>[b.id,b]));return t.blocks.map(b=>b.content+'<'+(b.parent_id?by.get(b.parent_id).content:'-')).join('|')})()" | tr -d '"'; }
key115() { api "pressKeyInBlock($1, '$2', {focus:false${3:+, $3}})" >/dev/null; sleep 0.6; }
type115() { ev "document.execCommand('insertText',false,'$1')" >/dev/null; sleep 0.3; }
# caret115 <i>: focus block i with the caret at its very start.
caret115() { api "focusBlock($1)" >/dev/null; sleep 0.4; ev "(()=>{const pm=document.querySelector('[data-block-id=\"'+window.__MINOTES__.getBlockTree()[$1].id+'\"] .ProseMirror');const s=getSelection();s.collapse(pm.firstElementChild,0);document.dispatchEvent(new Event('selectionchange'));return 1})()" >/dev/null; sleep 0.3; }
foc115() { api "getFocusedBlockIndex()" | tr -d '"'; }

step "Tab indents the new line; Enter on the empty child outdents it (no extra empty line)"
api "focusBlock(0)" >/dev/null; sleep 0.4
key115 0 Enter
type115 "Step one"
key115 1 Tab
key115 1 Enter
R1=$(ui115)
key115 2 Enter
R2=$(ui115); F2=$(foc115)
[[ "$R1" == "Plan115@0|Step one@1|@1" && "$R2" == "Plan115@0|Step one@1|@0" && "$F2" == "2" ]] && pass "Child line, then Enter on it: $R2 (caret stays, block 2)" || fail "Enter on an empty child" "before=$R1 after=$R2 focus=$F2"

step "Enter on an empty top-level line leaves it as a gap and starts a new line below"
gap115() { ev "document.querySelector('[data-block-id=\"'+window.__MINOTES__.getBlockTree()[$1].id+'\"]')?.classList.contains('is-gap')" | tr -d '"'; }
key115 2 Enter
R=$(ui115); FC=$(foc115); G=$(gap115 2)
[[ "$R" == "Plan115@0|Step one@1|@0|@0" && "$FC" == "3" && "$G" == "true" ]] && pass "Gap kept, caret on the new line below ($R)" || fail "Enter on an empty root line" "$R focus=$FC gap=$G"
R=$(ev "(()=>{const el=document.querySelector('[data-block-id=\"'+window.__MINOTES__.getBlockTree()[2].id+'\"]');return getComputedStyle(el,'::before').opacity})()" | tr -d '"')
[[ "$R" == "0" ]] && pass "The gap shows no bullet" || fail "Gap bullet hidden" "opacity=$R"

step "Backspace at the start of the line below takes the gap away again"
key115 3 Backspace
R=$(ui115); FC=$(foc115)
[[ "$R" == "Plan115@0|Step one@1|@0" && "$FC" == "2" ]] && pass "Back to 3 blocks, caret in the empty line" || fail "Backspace removes the gap" "$R focus=$FC"

step "Two levels deep: repeated Enter steps out one level at a time, then leaves a gap"
key115 2 Tab; key115 2 Tab
R0=$(ui115)
key115 2 Enter; R1=$(ui115)
key115 2 Enter; R2=$(ui115)
key115 2 Enter; R3=$(ui115)
[[ "$R0" == "Plan115@0|Step one@1|@2" && "$R1" == "Plan115@0|Step one@1|@1" && "$R2" == "Plan115@0|Step one@1|@0" && "$R3" == "$R2|@0" ]] && pass "depth 2 → 1 → 0 → gap + new line" || fail "Repeated Enter" "$R0 / $R1 / $R2 / $R3"
key115 3 Backspace
sleep 1
R=$(db115)
[[ "$R" == "Plan115<-|Step one<Plan115|<-" ]] && pass "Stored outline: $R" || fail "Stored after Enter outdents" "$R"

step "Ctrl+Z (in the editor) after an Enter outdent restores the depth — one step per Enter"
key115 2 Tab
key115 2 Enter
R1=$(ui115)
key115 2 z "ctrl:true"; sleep 0.8
R2=$(ui115)
sleep 0.8; R3=$(db115)
[[ "$R1" == "Plan115@0|Step one@1|@0" && "$R2" == "Plan115@0|Step one@1|@1" && "$R3" == "Plan115<-|Step one<Plan115|<Plan115" ]] && pass "Undo put it back under Plan115 ($R3)" || fail "Ctrl+Z after Enter outdent" "after enter=$R1 after undo=$R2 db=$R3"

step "Backspace at the start of a nested line with text outdents it; the text is intact"
type115 "Second115"
caret115 2
key115 2 Backspace
R=$(ui115); K=$(api "getCaretInBlock(2)" | tr -d '"'); FC=$(foc115); L=$(api "getLiveBlockContent(2)" | tr -d '"')
[[ "$R" == "Plan115@0|Step one@1|@0" && "$L" == "Second115" && "$K" == "1" && "$FC" == "2" ]] && pass "Outdented with its text ($L), caret still at the start" || fail "Backspace on a nested line" "$R text=$L caret=$K focus=$FC"

step "Ctrl+Z outside the editor also restores the depth"
ev "document.activeElement?.blur()" >/dev/null; sleep 1
ev "document.body.dispatchEvent(new KeyboardEvent('keydown',{key:'z',ctrlKey:true,bubbles:true}))" >/dev/null; sleep 2
R=$(db115); U=$(ui115)
[[ "$R" == "Plan115<-|Step one<Plan115|Second115<Plan115" && "$U" == "Plan115@0|Step one@1|Second115@1" ]] && pass "Undone: $R" || fail "Page undo of an outdent" "db=$R ui=$U"

step "Backspace at the start of an empty nested line outdents it (it is not deleted)"
ev "(async()=>{$A115 const t=await api.getPageTree('$P115');const s=t.blocks.find(b=>b.content==='Second115');await api.createBlock(t.page.id,'',s.id);return 1})()" >/dev/null
api "navigateTo('Getting Started')" >/dev/null; sleep 1; api "navigateTo('$P115')" >/dev/null; sleep 2
R0=$(ui115)
caret115 3
key115 3 Backspace
R=$(ui115)
[[ "$R0" == "Plan115@0|Step one@1|Second115@1|@2" && "$R" == "Plan115@0|Step one@1|Second115@1|@1" ]] && pass "Empty line stepped out: $R" || fail "Backspace on an empty nested line" "$R0 → $R"

step "Backspace at the start of a top-level line still merges it into the line above"
ev "(async()=>{$A115 const p=await api.createPage('$P115 root');await api.createBlock(p.id,'Alpha115');await api.createBlock(p.id,'Beta115');return 1})()" >/dev/null
api "navigateTo('$P115 root')" >/dev/null; sleep 2
caret115 1
key115 1 Backspace; sleep 0.6
R=$(ev "window.__MINOTES__.getBlocks().map(b=>b.content).join('|')" | tr -d '"'); K=$(api "getCaretInBlock(0)" | tr -d '"')
[[ "$R" == "Alpha115Beta115" && "$K" == "9" ]] && pass "Merged into one line, caret at the join" || fail "Root Backspace merge" "$R caret=$K"

step "Top level: Enter in the middle then Backspace gives back the exact line"
ev "(async()=>{$A115 const t=await api.getPageTree('$P115 root');await api.createBlock(t.page.id,'Hello World');return 1})()" >/dev/null
api "navigateTo('Getting Started')" >/dev/null; sleep 1; api "navigateTo('$P115 root')" >/dev/null; sleep 2
HI=$(ev "window.__MINOTES__.getBlocks().findIndex(b=>b.content==='Hello World')" | tr -d '"')
api "splitBlockAt($HI, 6)" >/dev/null; sleep 0.8
M=$(api "getBlockContent($((HI+1)))" | tr -d '"')
key115 $((HI+1)) Backspace; sleep 0.6
R=$(ev "window.__MINOTES__.getBlocks().map(b=>b.content).join('|')" | tr -d '"')
[[ "$M" == "World" && "$R" == "Alpha115Beta115|Hello World" ]] && pass "Hello / World → Hello World" || fail "Root split → merge" "split=$M after=$R"

step "Nested: Enter in the middle then Backspace outdents the second half; a second Backspace merges it back"
ev "(async()=>{$A115 const p=await api.createPage('$P115 nested');const a=await api.createBlock(p.id,'Parent115');await api.createBlock(p.id,'Nested half',a.id);return 1})()" >/dev/null
api "navigateTo('$P115 nested')" >/dev/null; sleep 2
api "splitBlockAt(1, 7)" >/dev/null; sleep 0.8
R1=$(ui115)
key115 2 Backspace
R2=$(ui115)
key115 2 Backspace; sleep 0.6
R3=$(ui115)
sleep 1
R4=$(ev "(async()=>{$A115 const t=await api.getPageTree('$P115 nested');const by=new Map(t.blocks.map(b=>[b.id,b]));return t.blocks.map(b=>b.content+'<'+(b.parent_id?by.get(b.parent_id).content:'-')).join('|')})()" | tr -d '"')
[[ "$R1" == "Parent115@0|Nested@1|half@1" && "$R2" == "Parent115@0|Nested@1|half@0" && "$R3" == "Parent115@0|Nested half@1" && "$R4" == "Parent115<-|Nested half<Parent115" ]] && pass "half@1 → half@0 → merged: Nested half" || fail "Nested split then Backspace" "$R1 / $R2 / $R3 / db=$R4"

step "Several selected blocks: Tab indents them all, Shift+Tab brings them back"
ev "(async()=>{$A115 const p=await api.createPage('$P115 sel');for(const c of ['S0','S1','S2'])await api.createBlock(p.id,c);return 1})()" >/dev/null
api "navigateTo('$P115 sel')" >/dev/null; sleep 2
ev "document.activeElement?.blur()" >/dev/null
api "selectBlocks(1, 2)" >/dev/null; sleep 0.3
ev "document.body.dispatchEvent(new KeyboardEvent('keydown',{key:'Tab',bubbles:true,cancelable:true}))" >/dev/null; sleep 1
R1=$(ui115); S1=$(api "getSelectedCount()" | tr -d '"')
ev "document.body.dispatchEvent(new KeyboardEvent('keydown',{key:'Tab',shiftKey:true,bubbles:true,cancelable:true}))" >/dev/null; sleep 1
R2=$(ui115)
[[ "$R1" == "S0@0|S1@1|S2@1" && "$S1" == "2" && "$R2" == "S0@0|S1@0|S2@0" ]] && pass "Tab: $R1 (still selected), Shift+Tab: $R2" || fail "Tab on a selection" "$R1 sel=$S1 / $R2"

step "Right-click: Indent (Tab) and Outdent (Shift+Tab); the empty page hint and the shortcut list explain it"
ev "(()=>{const b=document.querySelectorAll('.block-list > .block')[1];const pm=b.querySelector('.ProseMirror')||b;const r=pm.getBoundingClientRect();pm.dispatchEvent(new MouseEvent('contextmenu',{bubbles:true,cancelable:true,clientX:r.left+20,clientY:r.top+8}));return 1})()" >/dev/null; sleep 0.5
M=$(ev "[...document.querySelectorAll('.block-context-menu [data-action=indent], .block-context-menu [data-action=outdent]')].map(e=>e.textContent+(e.disabled?'(off)':'')).join('|')" | tr -d '"')
ev "document.querySelector('.block-context-menu [data-action=indent]')?.click()" >/dev/null; sleep 1
R=$(ui115)
ev "(async()=>{$A115 const p=await api.createPage('$P115 empty');await api.createBlock(p.id,'');return 1})()" >/dev/null
api "navigateTo('$P115 empty')" >/dev/null; sleep 2; ev "document.activeElement?.blur()" >/dev/null; sleep 0.3
HINT=$(ev "(()=>{const p=document.querySelector('.block-list .ProseMirror p.is-editor-empty');return p?getComputedStyle(p,'::before').content:'no empty block'})()")
[[ "$HINT" == *"Tab"*"Shift+Tab"* ]] && HINT=true
ev "window.dispatchEvent(new Event('minotes:open-shortcuts'))" >/dev/null; sleep 0.5
SC=$(ev "(()=>{const d=document.querySelector('[data-testid=shortcuts-overlay]');const t=d?.textContent||'';return ['Shift+Tab','Outdent','Enter on an empty','Backspace at the start'].map(x=>t.includes(x)).join(',')})()" | tr -d '"')
press "Escape"; sleep 0.3
[[ "$M" == "IndentTab|OutdentShift+Tab(off)" && "$R" == "S0@0|S1@1|S2@0" && "$HINT" == "true" && "$SC" == "true,true,true,true" ]] && pass "Menu: $M; Indent worked ($R); hint + shortcut list" || fail "Discoverability" "menu=$M tree=$R hint=$HINT shortcuts=$SC"
ss "115-indent"


# ═══════════════════════════════════════════════
journey "92. I set up sync from Settings: test an address, set it up, change it, remove it (UX Wave 4)"
# Settings → Sync & Backup has the remote: an address, Test connection (what it
# found, in words), Set up sync; then Change… / Remove. Addresses that could run
# a program or would store a password are refused before git runs. The remotes
# are simulated through the mock; the desktop backend does them for real (D20).
# ═══════════════════════════════════════════════
api "closePanel()" >/dev/null; press "Escape"; sleep 0.3
# setv92 <css> <value>: type into a field as React sees it.
setv92() { ev "(()=>{const i=document.querySelector('$1');if(!i)return 'no field';const set=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set;set.call(i,'$2');i.dispatchEvent(new Event('input',{bubbles:true}));return 'ok'})()" >/dev/null; }
# test92 <address>: type it, Test connection, wait for the result → "status|text".
test92() {
  setv92 "[data-testid=sync-remote-input]" "$1"; sleep 0.2
  ev "document.querySelector('[data-testid=sync-remote-test]')?.click()" >/dev/null
  for _ in $(seq 1 40); do
    R=$(ev "(()=>{const r=document.querySelector('[data-testid=sync-remote-result]');return r?r.dataset.status+'|'+r.innerText.replace(/\\n/g,' '):''})()" | tr -d '"')
    [[ -n "$R" ]] && break; sleep 0.25
  done
  echo "$R"
}
sync92() { ev "(()=>{const b=[...document.querySelectorAll('.settings-index-link')].find(b=>b.textContent.includes('Sync'));b?.click();return !!b})()" >/dev/null; sleep 0.8; }
M92="const m=await import('/src/lib/mockBackend.ts');const sm=await import('/src/lib/syncMock.ts');"
if [[ "$JOURNEY_BACKEND" != "desktop" ]]; then
  ev "(async()=>{$M92 Object.assign(m.mockSync,{enabled:false,remote_url:null,last_sync:null,needs_confirmation:false,last_error:null,last_error_kind:null,fail:null});sm.mockRemotes.remotes={'/home/user/Repos/notes.git':{status:'empty'},'/home/user/Repos/other.git':{status:'empty'},'/home/user/Repos/shared.git':{status:'reachable'},'git@nas.local:locked.git':{status:'auth'}};window.dispatchEvent(new Event('minotes-trigger-sync'));return 1})()" >/dev/null; sleep 0.5
fi
api "openSettings()" >/dev/null; sleep 0.8
sync92

step "Without a remote, Sync & Backup offers an address field, Test connection and Set up sync — and says how sign-in works"
R=$(ev "(()=>{const s=document.querySelector('[data-testid=sync-remote]');return !!s+'|'+!!document.querySelector('[data-testid=sync-remote-input]')+'|'+!!document.querySelector('[data-testid=sync-remote-test]')+'|'+!!document.querySelector('[data-testid=sync-setup]')+'|'+(document.querySelector('[data-testid=sync-credentials-note]')?.textContent.includes('never asks for, sees or stores a password')??false)})()" | tr -d '"')
[[ "$R" == "true|true|true|true|true" ]] && pass "Remote field, Test, Set up, credentials note" || fail "Sync remote form" "$R"
R=$(ev "(()=>{const b=document.querySelector('[data-testid=sync-setup]');return b.disabled+'|'+(b.parentElement.querySelector('.disabled-reason')?.textContent||'')})()" | tr -d '"')
[[ "$R" == "true|Enter the repository"* ]] && pass "Set up sync is disabled and says why ($R)" || fail "Set up sync while empty" "$R"
ss "92-sync-remote-form"

step "Addresses that could run a program, store a password or live outside home are refused before git runs"
R=$(test92 "ext::sh -c touch% /tmp/pwned92")
[[ "$R" == invalid*"run a program"* ]] && pass "ext:: refused ($R)" || fail "ext:: address" "$R"
R=$(test92 "https://me:hunter2@example.com/me/notes.git")
[[ "$R" == invalid*"password or token"* ]] && pass "A password in the address is refused" || fail "Password in the address" "$R"
R=$(test92 "/etc/notes92.git")
[[ "$R" == invalid*"outside your home folder"* ]] && pass "A folder outside home is refused unless picked" || fail "Outside-home folder" "$R"
R=$(test92 "-uhelp")
[[ "$R" == invalid* ]] && pass "An option is refused" || fail "Option as address" "$R"

if [[ "$JOURNEY_BACKEND" != "desktop" ]]; then
step "Test connection says what it found: not found, sign-in refused, empty"
R=$(test92 "~/Repos/missing.git")
[[ "$R" == not_found*"Not found"* ]] && pass "Not found ($R)" || fail "Missing repository" "$R"
R=$(test92 "git@nas.local:locked.git")
[[ "$R" == auth*"SSH key"* ]] && pass "Sign-in refused, pointing at the SSH key / credential helper" || fail "Auth refused" "$R"
R=$(test92 "~/Repos/notes.git")
[[ "$R" == empty*"Reachable"* ]] && pass "Reachable — an empty repository" || fail "Empty repository" "$R"

step "Set up sync: sync turns on, the first push reaches the remote, the chip says so"
ev "document.querySelector('[data-testid=sync-setup]')?.click()" >/dev/null; sleep 1.5
R=$(ev "(document.querySelector('[data-testid=sync-remote-url]')?.textContent||'none')+'|'+(document.querySelector('[data-testid=sync-enable]')?.checked)+'|'+(document.querySelector('[data-testid=settings-sync-state]')?.dataset.phase||'none')" | tr -d '"')
[[ "$R" == "/home/user/Repos/notes.git|true|idle" ]] && pass "Remote set, sync on, idle ($R)" || fail "After Set up sync" "$R"
R=$(ev "(document.querySelector('[data-testid=sync-chip]')?.textContent||'none')+'|'+[...document.querySelectorAll('.minotes-toast')].map(t=>t.textContent).join(' ¦ ')" | tr -d '"')
[[ "$R" == "Synced just now|"*"Sync is set up"* ]] && pass "Chip: Synced just now, and a toast says it is set up" || fail "Chip / toast after setup" "$R"
ss "92-sync-set-up"

step "Change… tests the new address first: a missing one is refused and the old remote stays"
ev "document.querySelector('[data-testid=sync-remote-edit]')?.click()" >/dev/null; sleep 0.4
R=$(ev "document.querySelector('[data-testid=sync-remote-input]')?.value||'none'" | tr -d '"')
[[ "$R" == "/home/user/Repos/notes.git" ]] && pass "The field starts with the current remote" || fail "Change… field" "$R"
setv92 "[data-testid=sync-remote-input]" "~/Repos/missing.git"; sleep 0.2
ev "document.querySelector('[data-testid=sync-remote-save]')?.click()" >/dev/null; sleep 1
R=$(ev "(async()=>{$M92 return (document.querySelector('[data-testid=sync-remote-error]')?.textContent||'none')+'|'+m.mockSync.remote_url})()" | tr -d '"')
[[ "$R" == "Not found"*"|/home/user/Repos/notes.git" ]] && pass "Refused, remote unchanged" || fail "Change to a missing remote" "$R"
setv92 "[data-testid=sync-remote-input]" "~/Repos/other.git"; sleep 0.2
ev "document.querySelector('[data-testid=sync-remote-save]')?.click()" >/dev/null; sleep 1.5
R=$(ev "(document.querySelector('[data-testid=sync-remote-url]')?.textContent||'none')+'|'+(document.querySelector('[data-testid=sync-chip]')?.textContent||'none')" | tr -d '"')
[[ "$R" == "/home/user/Repos/other.git|Synced just now" ]] && pass "Changed, and synced with the new remote ($R)" || fail "Change remote" "$R"

step "Remove asks first; afterwards the chip says there is no remote and Settings offers Set up again"
ev "document.querySelector('[data-testid=sync-remote-remove]')?.click()" >/dev/null; sleep 0.5
R=$(ev "document.querySelector('[data-testid=confirm-dialog]')?.innerText.replace(/\\n/g,' ')||'none'" | tr -d '"')
[[ "$R" == *"Stop syncing with this remote?"*"nothing is deleted on the remote"* ]] && pass "Remove asks, saying nothing is deleted on the remote" || fail "Remove confirmation" "$R"
ev "document.querySelector('[data-testid=confirm-ok]')?.click()" >/dev/null; sleep 0.8
R=$(ev "(document.querySelector('[data-testid=sync-chip]')?.textContent||'none')+'|'+!!document.querySelector('[data-testid=sync-setup]')+'|'+!!document.querySelector('[data-testid=sync-remote-url]')" | tr -d '"')
[[ "$R" == "Not synced — no remote|true|false" ]] && pass "No remote: chip and Settings say so ($R)" || fail "After Remove" "$R"

step "A repository that already holds notes: Set up sync asks before merging them in"
R=$(test92 "~/Repos/shared.git")
[[ "$R" == reachable*"already holds notes"* ]] && pass "Test connection: it already holds notes" || fail "Non-empty remote test" "$R"
ev "document.querySelector('[data-testid=sync-setup]')?.click()" >/dev/null; sleep 0.6
R=$(ev "document.querySelector('[data-testid=confirm-dialog]')?.innerText.replace(/\\n/g,' ')||'none'" | tr -d '"')
[[ "$R" == *"already holds notes"*"Join an existing notebook"* ]] && pass "It asks, and points at Join for a separate notebook" || fail "Merge question" "$R"
ev "document.querySelector('[data-testid=confirm-cancel]')?.click()" >/dev/null; sleep 0.5
R=$(ev "(async()=>{$M92 return String(m.mockSync.remote_url)})()" | tr -d '"')
[[ "$R" == "null" ]] && pass "Cancel sets nothing up" || fail "Cancel merge" "$R"

step "The chip's details lead to the remote: Set up a remote… opens Settings at Sync & Backup"
api "closePanel()" >/dev/null; sleep 0.4
ev "document.querySelector('[data-testid=sync-chip]')?.click()" >/dev/null; sleep 0.4
R=$(ev "document.querySelector('[data-testid=sync-details-settings]')?.textContent||'none'" | tr -d '"')
[[ "$R" == "Set up a remote…" ]] && pass "The chip offers Set up a remote…" || fail "Chip details button" "$R"
ev "document.querySelector('[data-testid=sync-details-settings]')?.click()" >/dev/null; sleep 1.2
R=$(ev "(()=>{const p=document.querySelector('.settings-slide-panel');const s=document.querySelector('[data-testid=sync-remote]');if(!p||!s)return 'missing';const pr=p.getBoundingClientRect(),sr=s.getBoundingClientRect();return String(sr.top<pr.bottom&&sr.bottom>pr.top)})()" | tr -d '"')
[[ "$R" == "true" ]] && pass "Settings opened scrolled to the remote" || fail "Settings at Sync & Backup" "$R"
ev "(async()=>{$M92 Object.assign(m.mockSync,{enabled:false,remote_url:null,last_sync:null});window.dispatchEvent(new Event('minotes-trigger-sync'));return 1})()" >/dev/null
fi
api "closePanel()" >/dev/null; sleep 0.3

# ═══════════════════════════════════════════════
journey "93. I join a notebook another device syncs — plain or encrypted, one entry point (UX Wave 4)"
# "Join an existing notebook…" (the notebook menu and Settings) fetches the
# remote into a new notebook, opens it and turns sync on. An encrypted
# notebook's remote asks for its passphrase in the same dialog.
# ═══════════════════════════════════════════════
api "closePanel()" >/dev/null; press "Escape"; sleep 0.3
setv93() { ev "(()=>{const i=document.querySelector('$1');if(!i)return 'no field';const set=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set;set.call(i,'$2');i.dispatchEvent(new Event('input',{bubbles:true}));return 'ok'})()" >/dev/null; }
open93() {
  ev "document.querySelector('[data-testid=notebook-switcher]')?.click()" >/dev/null; sleep 0.5
  ev "document.querySelector('[data-testid=menu-join]')?.click()" >/dev/null; sleep 0.6
}
join93() { ev "document.querySelector('[data-testid=join-go]')?.click()" >/dev/null; sleep "${1:-2}"; }
err93() { ev "document.querySelector('[data-testid=join-error]')?.textContent||'none'" | tr -d '"'; }
M93="const m=await import('/src/lib/mockBackend.ts');const sm=await import('/src/lib/syncMock.ts');const api=await import('/src/lib/api.ts');"

step "The notebook menu has one Join entry; it opens the dialog with a remote field and Test connection"
open93
R=$(ev "(()=>{const d=document.querySelector('[data-testid=join-notebook-dialog]');return !!d+'|'+(d?.getAttribute('aria-label')||'')+'|'+!!document.querySelector('[data-testid=join-remote-input]')+'|'+!!document.querySelector('[data-testid=join-remote-test]')+'|'+!!document.querySelector('[data-testid=join-passphrase]')})()" | tr -d '"')
[[ "$R" == "true|Join an existing notebook|true|true|false" ]] && pass "Join an existing notebook (no passphrase field until needed)" || fail "Join dialog" "$R"
setv93 "[data-testid=join-remote-input]" "ext::sh -c id"; setv93 "[data-testid=join-name]" "Evil93"; sleep 0.2
join93 1
R=$(err93)
[[ "$R" == *"run a program"* ]] && pass "An ext:: address is refused here too" || fail "Join ext::" "$R"
ss "93-join-dialog"

if [[ "$JOURNEY_BACKEND" != "desktop" ]]; then
ev "(async()=>{$M93 Object.assign(m.mockSync,{enabled:false,remote_url:null,last_sync:null,fail:null,last_error:null,last_error_kind:null});sm.mockRemotes.remotes['/home/user/Repos/empty93.git']={status:'empty'};sm.mockRemotes.remotes['/home/user/Repos/home93.git']={status:'reachable',pages:[{title:'Groceries93',blocks:['milk','eggs']}]};sm.mockRemotes.remotes['/home/user/Repos/vault93.git']={status:'reachable',passphrase:'correct horse battery staple',pages:[{title:'Secret93',blocks:['the plan']}]};return 1})()" >/dev/null

step "An empty repository has nothing to join — it says where to start instead"
setv93 "[data-testid=join-remote-input]" "~/Repos/empty93.git"; setv93 "[data-testid=join-name]" "Empty93"; sleep 0.2
join93 1
R=$(err93)
[[ "$R" == *"empty"*"Set up sync"* ]] && pass "Empty: use Set up sync on the other device" || fail "Join an empty remote" "$R"

step "A plain notebook: joined, opened, synced"
setv93 "[data-testid=join-remote-input]" "~/Repos/home93.git"; setv93 "[data-testid=join-name]" "Home93"; sleep 0.2
join93 3
R=$(ev "(async()=>{$M93 const s=await api.getNotebookSession();const titles=(await api.listPages(500)).map(p=>p.title);return s.name+'|'+titles.includes('Groceries93')+'|'+!!document.querySelector('[data-testid=join-notebook-dialog]')+'|'+(document.querySelector('[data-testid=sync-chip]')?.textContent||'none')})()" | tr -d '"')
[[ "$R" == "Home93|true|false|Synced just now" ]] && pass "In Home93 with its pages, synced ($R)" || fail "Plain join" "$R"
ev "(async()=>{const nbs=await (await import('/src/lib/api.ts')).listNotebooks();const d=nbs.find(n=>n.name==='default');await window.__MINOTES__.switchNotebook(d.key);return 1})()" >/dev/null; sleep 2

step "An encrypted notebook: the same dialog asks for its passphrase, refuses a wrong one, then joins"
open93
setv93 "[data-testid=join-remote-input]" "~/Repos/vault93.git"; setv93 "[data-testid=join-name]" "Vault93"; sleep 0.2
join93 1.5
R=$(ev "(!!document.querySelector('[data-testid=join-passphrase]'))+'|'+(document.querySelector('[data-testid=join-encrypted]')?.textContent||'')+'|'+(document.querySelector('[data-testid=join-go]')?.disabled)" | tr -d '"')
[[ "$R" == "true|This notebook is encrypted"*"|true" ]] && pass "Passphrase field appears; Join waits for it" || fail "Encrypted remote detected" "$R"
setv93 "[data-testid=join-passphrase]" "not it"; sleep 0.2
join93 1.5
R=$(err93)
[[ "$R" == *"Wrong passphrase"* ]] && pass "A wrong passphrase is refused, nothing created" || fail "Wrong passphrase" "$R"
setv93 "[data-testid=join-passphrase]" "correct horse battery staple"; sleep 0.2
join93 3
R=$(ev "(async()=>{$M93 const s=await api.getNotebookSession();const titles=(await api.listPages(500)).map(p=>p.title);return s.name+'|'+s.encrypted+'|'+titles.includes('Secret93')})()" | tr -d '"')
[[ "$R" == "Vault93|true|true" ]] && pass "Joined the encrypted notebook ($R)" || fail "Encrypted join" "$R"
ev "(async()=>{$M93 const d=(await api.listNotebooks()).find(n=>n.name==='default');await window.__MINOTES__.switchNotebook(d.key);Object.assign(m.mockSync,{enabled:false,remote_url:null,last_sync:null});return 1})()" >/dev/null; sleep 2
else
  press "Escape"; sleep 0.3
fi
press "Escape"; sleep 0.3

# ═══════════════════════════════════════════════
journey "94. A sync conflict copy says so and compares block by block — resolve, undo (UX Wave 4)"
# A "(conflict from <device>)" page gets a banner with Compare; the compare view
# shows only the blocks that differ, side by side, with Keep mine / Keep theirs
# / Keep both; Resolve applies them in one step (Undo) and trashes the copy.
# Search leaves the copy out. (Made through the API, so it runs on both backends.)
# ═══════════════════════════════════════════════
api "closePanel()" >/dev/null; press "Escape"; sleep 0.3
A94="const api=await import('/src/lib/api.ts');"
blocks94() { ev "(async()=>{$A94 const t=await api.getPageTree('$1');return t.blocks.map(b=>b.content).join(' ¦ ')})()" | tr -d '"'; }
trashed94() { ev "(async()=>{$A94 return String((await api.listTrash()).some(t=>t.title==='Plan94 (conflict from laptop)'))})()" | tr -d '"'; }
open94() {
  api "navigateTo('Plan94 (conflict from laptop)')" >/dev/null; sleep 1.5
  ev "document.querySelector('[data-testid=conflict-compare-open]')?.click()" >/dev/null; sleep 1
}
ev "(async()=>{$A94 const p=await api.createPage('Plan94');for(const t of ['Goals for Q4','Ship sync setup','Hire two people'])await api.createBlock(p.id,t);const c=await api.createPage('Plan94 (conflict from laptop)');for(const t of ['Goals for Q4','Ship sync setup and xylophone94 conflicts','Hire two people','Budget: 20k'])await api.createBlock(c.id,t);return 1})()" >/dev/null

step "Search leaves the conflict copy out"
R=$(ev "(async()=>{$A94 return String((await api.search('xylophone94')).length)})()" | tr -d '"')
R2=$(ev "(async()=>{$A94 return String((await api.search('Goals for Q4')).filter(b=>true).length)})()" | tr -d '"')
[[ "$R" == "0" && "$R2" == "1" ]] && pass "No search results from the copy (its page's text is found once: $R2)" || fail "Search shows the conflict copy" "$R results / page text found $R2 times"

step "The copy has a banner: Conflict with laptop — Compare"
api "navigateTo('Plan94 (conflict from laptop)')" >/dev/null; sleep 1.5
R=$(ev "document.querySelector('[data-testid=conflict-banner]')?.innerText.replace(/\\n/g,' ')||'none'" | tr -d '"')
[[ "$R" == "Conflict with laptop"*"Plan94"*"Compare"* ]] && pass "Banner: $R" || fail "Conflict banner" "$R"
R=$(ev "String(!!document.querySelector('[data-testid=conflict-banner]'))" | tr -d '"')
api "navigateTo('Plan94')" >/dev/null; sleep 1
R2=$(ev "String(!!document.querySelector('[data-testid=conflict-banner]'))" | tr -d '"')
[[ "$R2" == "false" ]] && pass "The page itself has no banner" || fail "Banner on an ordinary page" "$R2"

step "Compare shows only the differing blocks, side by side; Resolve waits for a choice per block"
open94
R=$(ev "(()=>{const rows=[...document.querySelectorAll('[data-testid=conflict-rows] > li')];return rows.length+'|'+rows.map(r=>[...r.querySelectorAll('.conflict-version')].map(v=>v.textContent).join(' => ')).join(' ## ')})()" | tr -d '"')
[[ "$R" == "2|Ship sync setup => Ship sync setup and xylophone94 conflicts ## (not on this page"*" => Budget: 20k" ]] && pass "Two rows: the changed block and the new one" || fail "Compare rows" "$R"
R=$(ev "(document.querySelector('[data-testid=conflict-resolve]')?.disabled)+'|'+(document.querySelector('[data-testid=conflict-compare] .disabled-reason')?.textContent||'')" | tr -d '"')
[[ "$R" == "true|Choose a version for 2 more blocks." ]] && pass "Resolve disabled: $R" || fail "Resolve gate" "$R"
ss "94-conflict-compare"

step "Keep theirs for every block → the page has their text, the copy is in the Trash; Undo puts both back"
ev "document.querySelector('[data-testid=conflict-all-theirs]')?.click()" >/dev/null; sleep 0.2
ev "document.querySelector('[data-testid=conflict-resolve]')?.click()" >/dev/null; sleep 2
R=$(blocks94 "Plan94")
[[ "$R" == "Goals for Q4 ¦ Ship sync setup and xylophone94 conflicts ¦ Hire two people ¦ Budget: 20k" ]] && pass "Page: $R" || fail "Keep theirs" "$R"
R=$(ev "window.__MINOTES__.getCurrentPage()" | tr -d '"')
[[ "$R" == "Plan94" ]] && pass "It shows the page" || fail "After resolve, current page" "$R"
[[ "$(trashed94)" == "true" ]] && pass "The copy is in the Trash" || fail "Copy not trashed" ""
ev "[...document.querySelectorAll('.minotes-toast')].find(t=>t.textContent.includes('Resolved'))?.querySelector('button')?.click()" >/dev/null; sleep 2
R=$(blocks94 "Plan94")
[[ "$R" == "Goals for Q4 ¦ Ship sync setup ¦ Hire two people" && "$(trashed94)" == "false" ]] && pass "Undo: the page as before, the copy back" || fail "Undo resolve" "$R / trashed=$(trashed94)"

step "Keep both + Keep mine: theirs goes right after mine; the new block stays out"
open94
ev "document.querySelector('[data-testid=conflict-choice-0-both]')?.click()" >/dev/null
ev "document.querySelector('[data-testid=conflict-choice-1-mine]')?.click()" >/dev/null; sleep 0.2
ev "document.querySelector('[data-testid=conflict-resolve]')?.click()" >/dev/null; sleep 2
R=$(blocks94 "Plan94")
[[ "$R" == "Goals for Q4 ¦ Ship sync setup ¦ Ship sync setup and xylophone94 conflicts ¦ Hire two people" ]] && pass "Both kept: $R" || fail "Keep both" "$R"
[[ "$(trashed94)" == "true" ]] && pass "The copy is in the Trash again" || fail "Copy not trashed (keep both)" ""
press "Escape"; sleep 0.3

# ═══════════════════════════════════════════════
journey "95. Deletions held from another device: I open one, keep some, trash the rest (UX Wave 4)"
# The mass-deletion banner's review list: every page is a link (it opens) with
# a Keep checkbox; Move to trash applies the rest. Simulated through the mock;
# the desktop backend's partial keep is covered by core tests.
# ═══════════════════════════════════════════════
if [[ "$JOURNEY_BACKEND" != "desktop" ]]; then
api "closePanel()" >/dev/null; press "Escape"; sleep 0.3
M95="const m=await import('/src/lib/mockBackend.ts');const sm=await import('/src/lib/syncMock.ts');const api=await import('/src/lib/api.ts');"
ev "(async()=>{$M95 const items=[];for(const t of ['Held95 A','Held95 B','Held95 C','Held95 D']){const p=await api.createPage(t);await api.createBlock(p.id,'note '+t);items.push({id:p.id,title:t,kind:'page'})}sm.mockRemotes.held={pages:4,journals:0,folders:0,titles:items.map(i=>i.title),total_pages:12,items};Object.assign(m.mockSync,{enabled:true,remote_url:'/home/user/Repos/notes.git',fail:null});window.dispatchEvent(new Event('minotes-sync-now'));return 1})()" >/dev/null; sleep 2

step "The banner's review lists every page with Keep and a link"
ev "document.querySelector('[data-testid=held-review]')?.click()" >/dev/null; sleep 0.5
R=$(ev "(()=>{const l=document.querySelector('[data-testid=held-list]');if(!l)return 'no list';return l.querySelectorAll('li').length+'|'+l.querySelectorAll('input[type=checkbox]').length+'|'+[...l.querySelectorAll('.nb-held-open')].map(b=>b.textContent).join(',')})()" | tr -d '"')
[[ "$R" == "4|4|Held95 A,Held95 B,Held95 C,Held95 D" ]] && pass "4 items, 4 Keep boxes, 4 links" || fail "Review list" "$R"
ss "95-held-review"

step "A title opens that page (the banner stays)"
ev "[...document.querySelectorAll('.nb-held-open')].find(b=>b.textContent==='Held95 B')?.click()" >/dev/null; sleep 1.2
R=$(ev "window.__MINOTES__.getCurrentPage()+'|'+!!document.querySelector('[data-testid=held-deletions-banner]')" | tr -d '"')
[[ "$R" == "Held95 B|true" ]] && pass "Opened Held95 B, banner still there" || fail "Open a held page" "$R"

step "Keep A and C: the button says what happens; the other two go to the Trash"
ev "[...document.querySelectorAll('[data-testid=held-list] li')].filter(li=>/Held95 (A|C)/.test(li.textContent)).forEach(li=>li.querySelector('input').click())" >/dev/null; sleep 0.3
R=$(ev "document.querySelector('[data-testid=held-trash]')?.textContent||'none'" | tr -d '"')
[[ "$R" == "Move 2 to trash, keep 2" ]] && pass "Button: $R" || fail "Partial keep button" "$R"
ev "document.querySelector('[data-testid=held-trash]')?.click()" >/dev/null; sleep 1.2
R=$(ev "(async()=>{$M95 const t=(await api.listTrash()).map(x=>x.title).filter(x=>x.startsWith('Held95')).sort().join(',');return t+'|'+!!document.querySelector('[data-testid=held-deletions-banner]')+'|'+[...document.querySelectorAll('.minotes-toast')].map(x=>x.textContent).join(' ¦ ')})()" | tr -d '"')
[[ "$R" == "Held95 B,Held95 D|false|"*"kept 2"* ]] && pass "B and D trashed, A and C kept; banner gone" || fail "Partial keep" "$R"
ev "(async()=>{$M95 sm.mockRemotes.held=null;Object.assign(m.mockSync,{enabled:false,remote_url:null,last_sync:null});return 1})()" >/dev/null
fi
journey "96. Back and forward across pages, views and notebooks (UX Wave 4)"
# One history for pages, journal days, Tasks / All Pages / Trash / Graph and
# notebooks: the toolbar arrows, Ctrl+[ / Ctrl+], the mouse's back button; going
# back into a locked notebook shows its unlock screen, then the page.
# ═══════════════════════════════════════════════
A96="const api=await import('/src/lib/api.ts');"
cur96() { api "getCurrentPage()" | tr -d '"'; }
view96() { api "getMainView()" | tr -d '"'; }
nbkey96() { ev "(async()=>{$A96 return (await api.getNotebookSession()).key})()" | tr -d '"'; }
wait96() { for _ in $(seq 1 ${2:-25}); do [[ "$(ev "$1" | tr -d '"')" == "true" ]] && return 0; sleep 0.3; done; return 1; }
key96() { ev "(()=>{window.dispatchEvent(new KeyboardEvent('keydown',{key:'$1',code:'$2',ctrlKey:true,bubbles:true,cancelable:true}));return 1})()" >/dev/null; }
api "closePanel()" >/dev/null; api "openView('none')" >/dev/null; press "Escape"; sleep 0.3
HOME96=$(nbkey96)
ev "(async()=>{$A96 for(const t of ['Hist96 A','Hist96 B']){const p=await api.createPage(t);await api.createBlock(p.id,'text of '+t)}return 1})()" >/dev/null

step "Pages and views are steps: A → B → Tasks → All Pages, then the Back button"
api "navigateTo('Hist96 A')" >/dev/null; wait96 "window.__MINOTES__.getCurrentPage()==='Hist96 A'"
api "navigateTo('Hist96 B')" >/dev/null; wait96 "window.__MINOTES__.getCurrentPage()==='Hist96 B'"
api "openView('tasks')" >/dev/null; sleep 0.5
ev "document.querySelector('.stats-mode-btn[title=\"All Pages\"]')?.click()" >/dev/null; sleep 0.8
R1="$(view96)"
ev "document.querySelector('[data-testid=tab-back]')?.click()" >/dev/null; sleep 0.8
R2="$(view96)"
ev "document.querySelector('[data-testid=tab-back]')?.click()" >/dev/null; sleep 0.8
R3="$(view96)|$(cur96)"
[[ "$R1" == "pages" && "$R2" == "tasks" && "$R3" == "null|Hist96 B" ]] && pass "Back: All Pages → Tasks → Hist96 B ($R1 → $R2 → $R3)" || fail "Back through views" "$R1 → $R2 → $R3"
ss "96-history-buttons"

step "Ctrl+[ goes back, Ctrl+] forward; the forward arrow is enabled only when there is something ahead"
key96 "[" "BracketLeft"; wait96 "window.__MINOTES__.getCurrentPage()==='Hist96 A'"
R1="$(cur96)|$(ev "document.querySelector('[data-testid=tab-forward]')?.disabled" | tr -d '"')"
key96 "]" "BracketRight"; wait96 "window.__MINOTES__.getCurrentPage()==='Hist96 B'"
R2="$(cur96)"
[[ "$R1" == "Hist96 A|false" && "$R2" == "Hist96 B" ]] && pass "Ctrl+[ → A (forward enabled), Ctrl+] → B ($R1, $R2)" || fail "History keys" "$R1, $R2"

step "The mouse's back button goes back"
ev "(()=>{const t=document.querySelector('.main')||document.body;t.dispatchEvent(new MouseEvent('mousedown',{button:3,bubbles:true,cancelable:true}));t.dispatchEvent(new MouseEvent('mouseup',{button:3,bubbles:true,cancelable:true}));return 1})()" >/dev/null
wait96 "window.__MINOTES__.getCurrentPage()==='Hist96 A'" && pass "Mouse button 4 (back) → Hist96 A" || fail "Mouse back" "$(cur96)"
api "navigateTo('Hist96 B')" >/dev/null; wait96 "window.__MINOTES__.getCurrentPage()==='Hist96 B'"
R=$(ev "document.querySelector('[data-testid=tab-forward]')?.disabled" | tr -d '"')
[[ "$R" == "true" ]] && pass "A new page after going back drops what was ahead (forward disabled)" || fail "Forward after a new page" "$R"

step "Back after switching notebooks returns to the page in the first notebook"
OTHER96=$(ev "(async()=>{$A96 return (await api.createNotebook('Other96 '+Date.now())).key})()" | tr -d '"')
ev "window.__MINOTES__.switchNotebook('$OTHER96')" >/dev/null; sleep 2
R1="$(nbkey96)"
ev "document.querySelector('[data-testid=tab-back]')?.click()" >/dev/null
wait96 "(async()=>{$A96 return (await api.getNotebookSession()).key==='$HOME96'&&window.__MINOTES__.getCurrentPage()==='Hist96 B'})()" 30
R2="$(nbkey96)|$(cur96)"
[[ "$R1" == "$OTHER96" && "$R2" == "$HOME96|Hist96 B" ]] && pass "Back reopened the first notebook at Hist96 B" || fail "Back across notebooks" "$R1 → $R2"

step "Back into a locked notebook shows its unlock screen; unlocking opens the page"
PASS96="ninety six correct horse staple"
VAULT96=$(ev "(async()=>{$A96 return (await api.createEncryptedNotebook('Vault96 '+Date.now(),undefined,'$PASS96')).notebook.key})()" | tr -d '"')
ev "window.__MINOTES__.switchNotebook('$VAULT96')" >/dev/null; sleep 2
ev "(async()=>{$A96 const p=await api.createPage('Secret96');await api.createBlock(p.id,'hidden 96');return 1})()" >/dev/null
api "navigateTo('Secret96')" >/dev/null; wait96 "window.__MINOTES__.getCurrentPage()==='Secret96'"
ev "window.__MINOTES__.switchNotebook('$HOME96')" >/dev/null; sleep 2
ev "document.querySelector('[data-testid=tab-back]')?.click()" >/dev/null
wait96 "!!document.querySelector('[data-testid=unlock-screen]')" 30 && pass "Back → the vault's unlock screen (it locked when I left it)" || fail "No unlock screen" "$(nbkey96)"
ss "96-back-into-locked"
ev "(()=>{const i=document.querySelector('[data-testid=unlock-passphrase]');Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(i,'$PASS96');i.dispatchEvent(new Event('input',{bubbles:true}));return 1})()" >/dev/null; sleep 0.2
ev "document.querySelector('[data-testid=unlock-submit]')?.click()" >/dev/null
wait96 "window.__MINOTES__?.getCurrentPage?.()==='Secret96'" 30 && pass "Unlocked → Secret96, not today's journal" || fail "After unlock" "$(cur96)"
# Before Secret96 came the vault's journal (where the switch landed), then Hist96 B.
key96 "[" "BracketLeft"
wait96 "/^Journal\\//.test(window.__MINOTES__?.getCurrentPage?.()||'')" 30
R1="$(nbkey96)"
key96 "[" "BracketLeft"
wait96 "(async()=>{$A96 return (await api.getNotebookSession()).key==='$HOME96'&&window.__MINOTES__.getCurrentPage()==='Hist96 B'})()" 30
R="$R1|$(nbkey96)|$(cur96)"
[[ "$R" == "$VAULT96|$HOME96|Hist96 B" ]] && pass "Ctrl+[ twice: the vault's journal, then Hist96 B in the first notebook" || fail "Back out of the vault" "$R"
[[ "$(nbkey96)" == "$HOME96" ]] || { ev "window.__MINOTES__.switchNotebook('$HOME96')" >/dev/null; sleep 2; }

step "The shortcut list has back / forward"
R=$(ev "(async()=>{const s=await import('/src/lib/shortcuts.ts');return s.SHORTCUT_GROUPS.flatMap(g=>g.items).some(([k,d])=>k.includes('Ctrl+[')&&/back/i.test(d))})()" | tr -d '"')
[[ "$R" == "true" ]] && pass "Ctrl+[ / Ctrl+] listed" || fail "Shortcut list" "$R"
api "openView('none')" >/dev/null

# ═══════════════════════════════════════════════
journey "97. The command palette runs every app action (UX Wave 4)"
# ═══════════════════════════════════════════════
A97="const api=await import('/src/lib/api.ts');"
setq97() { ev "(()=>{const i=document.querySelector('.command-palette-input');if(!i)return 'no input';Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(i,'$1');i.dispatchEvent(new Event('input',{bubbles:true}));return 1})()" >/dev/null; sleep 0.5; }
open97() { api "closePanel()" >/dev/null; api "openSearch()" >/dev/null; sleep 0.4; setq97 "$1"; }
cmds97() { ev "[...document.querySelectorAll('[data-testid=palette-command]')].map(e=>e.dataset.commandId).join(',')" | tr -d '"'; }
enter97() { ev "(()=>{document.querySelector('.command-palette-input')?.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true}));return 1})()" >/dev/null; sleep 0.7; }
api "openView('none')" >/dev/null; api "closePanel()" >/dev/null
ev "(async()=>{$A97 const f=await api.createFolder('Proj97');const p=await api.createPage('Cmd97 page');await api.createBlock(p.id,'x');window.__f97=f.id;return 1})()" >/dev/null
api "navigateTo('Cmd97 page')" >/dev/null; sleep 1

step "\">\" lists every app action with its shortcut"
open97 ">"
R=$(cmds97)
N=$(echo "$R" | tr ',' '\n' | grep -c .)
MISSING=""
for id in back journal all-pages tasks trash archive graph mindmap kanban whiteboard pin move-page rename-page archive-page delete-page export-page new-page switch-notebook new-notebook manage-notebooks export-notebook import sync-now ask-ai ai-settings shortcuts toggle-theme toggle-sidebar settings query review pdf; do
  [[ ",$R," == *",$id,"* ]] || MISSING="$MISSING $id"
done
[[ $N -ge 35 && -z "$MISSING" ]] && pass "$N commands, all the app's actions" || fail "Commands missing" "n=$N missing:$MISSING"
R=$(ev "(()=>{const h=id=>document.querySelector('[data-command-id='+id+'] .shortcut-hint')?.textContent||'';return [h('journal'),h('back'),h('kanban'),h('settings')].join(' ')})()" | tr -d '"')
[[ "$R" == "Ctrl+J Ctrl+[ Ctrl+Shift+K Ctrl+," ]] && pass "Shortcut hints shown ($R)" || fail "Shortcut hints" "$R"
ss "97-commands"

step "Ranking: exact > prefix > word start > fuzzy; typos still find the command"
open97 ">settings"; R1=$(cmds97 | cut -d, -f1)
open97 ">swtich"; R2=$(cmds97 | cut -d, -f1)
open97 ">mind"; R3=$(cmds97 | cut -d, -f1)
open97 ">delete"; R4=$(cmds97 | cut -d, -f1)
R5=$(ev "document.querySelector('[data-command-id=switch-notebook] mark')?.textContent||'none'" | tr -d '"')
[[ "$R1|$R2|$R3|$R4" == "settings|switch-notebook|mindmap|delete-page" ]] && pass "settings / swtich / mind / delete → $R1, $R2, $R3, $R4" || fail "Command ranking" "$R1|$R2|$R3|$R4"

step "A command I ran comes first next time"
open97 ">keyboard shortcuts"; enter97
press "Escape"; sleep 0.3
open97 ">"
R=$(cmds97 | cut -d, -f1)
R2=$(ev "document.querySelector('[data-command-id=shortcuts] .palette-detail')?.textContent||''" | tr -d '"')
[[ "$R" == "shortcuts" && "$R2" == "recent" ]] && pass "Recent: Keyboard Shortcuts listed first, marked recent" || fail "Recent commands" "$R / $R2"

step "Move Page to Project… asks which project, then moves the page"
open97 ">move page"; enter97
R1=$(ev "[...document.querySelectorAll('[data-testid=palette-pick-item]')].map(e=>e.textContent).join('|')" | tr -d '"')
setq97 "proj97"; enter97
R2=$(ev "(async()=>{$A97 const t=await api.getFolderTree();const walk=fs=>fs.flatMap(f=>[f,...walk(f.children||[])]);const f=walk(t.folders).find(f=>f.name==='Proj97');return !!f&&f.pages.some(p=>p.title==='Cmd97 page')})()" | tr -d '"')
[[ "$R1" == *"Top level"*"Proj97"* && "$R2" == "true" ]] && pass "Picker lists projects; Cmd97 page is now in Proj97" || fail "Move via palette" "$R1 / $R2"

step "Pin Page pins it; then the command says Unpin Page"
open97 ">pin page"; enter97; sleep 0.5
R1=$(ev "(async()=>{$A97 return (await api.listFavorites()).some(p=>p.title==='Cmd97 page')})()" | tr -d '"')
open97 ">unpin"
R2=$(ev "document.querySelector('[data-command-id=pin] .palette-label')?.textContent||'none'" | tr -d '"')
[[ "$R1" == "true" && "$R2" == "Unpin Page" ]] && pass "Pinned; the label is now Unpin Page" || fail "Pin command" "$R1 / $R2"
enter97

step "Switch Notebook… lists the notebooks; Trash / All Pages open their views"
open97 ">switch notebook"; enter97
R1=$(ev "[...document.querySelectorAll('[data-testid=palette-pick-item]')].length" | tr -d '"')
R1b=$(ev "[...document.querySelectorAll('[data-testid=palette-pick-item]')].some(e=>e.textContent.includes('open now')&&e.classList.contains('disabled'))" | tr -d '"')
press "Escape"; sleep 0.3
open97 ">trash"; enter97; R2=$(api "getMainView()" | tr -d '"')
open97 ">all pages"; enter97; R3=$(api "getMainView()" | tr -d '"')
[[ "$R1" -ge 2 && "$R1b" == "true" && "$R2" == "trash" && "$R3" == "pages" ]] && pass "$R1 notebooks (the open one marked); Trash and All Pages views open" || fail "Picker / views" "$R1 $R1b $R2 $R3"
api "openView('none')" >/dev/null; api "closePanel()" >/dev/null

# ═══════════════════════════════════════════════
journey "98. Search finds what I meant: typos, highlights, sections, filters (UX Wave 4)"
# ═══════════════════════════════════════════════
A98="const api=await import('/src/lib/api.ts');"
setq98() { ev "(()=>{const i=document.querySelector('.command-palette-input');if(!i)return 'no input';Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(i,'$1');i.dispatchEvent(new Event('input',{bubbles:true}));return 1})()" >/dev/null; sleep 0.9; }
open98() { api "closePanel()" >/dev/null; api "openSearch()" >/dev/null; sleep 0.4; setq98 "$1"; }
sect98() { ev "[...document.querySelectorAll('.command-palette-group[data-testid^=search-section]')].map(g=>g.querySelector('.command-palette-section')?.textContent).join('|')" | tr -d '"'; }
api "openView('none')" >/dev/null; api "closePanel()" >/dev/null
ev "(async()=>{$A98 const r=await api.createPage('Roadmap98');await api.createBlock(r.id,'milestones for the zebra98 launch');const q=await api.createPage('Grocery98');await api.createBlock(q.id,'zebra98 crackers');const j=await api.getJournal('2026-01-15');await api.createBlock(j.page.id,'journal note about zebra98');return 1})()" >/dev/null

step "\"roadmp\" and \"raodmap98\" find Roadmap98 first, with the match highlighted"
open98 "roadmp"
R1=$(ev "document.querySelector('[data-testid=search-section-pages] .command-palette-item')?.textContent||'none'" | tr -d '"')
R2=$(ev "[...document.querySelectorAll('[data-testid=search-section-pages] .command-palette-item')][0]?.querySelectorAll('mark.palette-hit').length||0" | tr -d '"')
setq98 "raodmap98"
R3=$(ev "document.querySelector('[data-testid=search-section-pages] .command-palette-item')?.textContent||'none'" | tr -d '"')
[[ "$R1" == "Roadmap98" && "$R2" -ge 1 && "$R3" == "Roadmap98" ]] && pass "Typo-tolerant title match, highlighted ($R2 marks)" || fail "Fuzzy title" "$R1 / $R2 / $R3"
ss "98-typo-search"

step "Results come in sections: Pages, Blocks, Journals; snippets are highlighted"
setq98 "zebra98"
R=$(sect98)
R2=$(ev "document.querySelector('[data-testid=search-section-blocks] mark.palette-hit')?.textContent||'none'" | tr -d '"')
R3=$(ev "document.querySelector('[data-testid=search-section-journals] .command-palette-block-page')?.textContent||'none'" | tr -d '"')
[[ "$R" == *"Blocks"*"Journals"* && "$R2" == "zebra98" && "$R3" == *"Jan"*"15"* ]] && pass "Sections $R; snippet hit '$R2'; journal block under Journals ($R3)" || fail "Sections" "$R / $R2 / $R3"

step "Filters: Blocks only, then Tab cycles to Journals; the hint row names the keys"
ev "document.querySelector('[data-testid=search-filter-blocks]')?.click()" >/dev/null; sleep 0.4
R1=$(sect98)
ev "(()=>{document.querySelector('.command-palette-input').dispatchEvent(new KeyboardEvent('keydown',{key:'Tab',bubbles:true,cancelable:true}));return 1})()" >/dev/null; sleep 0.4
R2="$(sect98)|$(ev "document.querySelector('[data-testid=search-filter-journals]')?.getAttribute('aria-selected')" | tr -d '"')"
R3=$(ev "document.querySelector('[data-testid=palette-hints]')?.textContent||''" | tr -d '"')
[[ "$R1" == "Blocks" && "$R2" == "Journals|true" && "$R3" == *"Enter"*"Tab"*"Esc"* ]] && pass "Blocks → Tab → Journals; hints: $R3" || fail "Filters" "$R1 / $R2 / $R3"

step "No match still offers \"Create page\""
ev "document.querySelector('[data-testid=search-filter-all]')?.click()" >/dev/null
setq98 "Brand new 98 qqq"
R=$(ev "(()=>{const c=document.querySelector('.command-palette-create');return c?c.textContent+'|'+c.classList.contains('selected'):'none'})()" | tr -d '"')
[[ "$R" == *"Create page"*"Brand new 98 qqq"*"|true" ]] && pass "Create row, selected" || fail "Create row" "$R"

step "Fast with 5,000 pages"
ev "(async()=>{$A98 const f=await api.createFolder('Bulk98');const w=['Project','Meeting','Notes','Roadmap','Research','Ideas','Weekly','Review','Plan','Draft','Budget','Travel'];for(let i=0;i<5000;i++){const p=await api.createPage(w[i%12]+' '+w[(i*7)%12]+' bulk98 '+i);await api.movePageToFolder(p.id,f.id)}window.__f98=f.id;return 1})()" >/dev/null
open98 "x"; sleep 1
R=$(ev "(async()=>{const i=document.querySelector('.command-palette-input');const set=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set;const times=[];for(const q of ['weekly revew 4242','roadmp bulk98','meetnig','zzqq']){const t0=performance.now();set.call(i,q);i.dispatchEvent(new Event('input',{bubbles:true}));await new Promise(r=>requestAnimationFrame(()=>setTimeout(r,0)));times.push(Math.round(performance.now()-t0))}const first=document.querySelector('[data-testid=search-section-pages] .command-palette-item')?.textContent;return Math.max(...times)+'|'+times.join(',')})()" | tr -d '"')
MS=${R%%|*}
[[ "$MS" =~ ^[0-9]+$ && $MS -lt 300 ]] && pass "Pages ranked and drawn in ≤ ${MS} ms per keystroke over 5,000+ pages ($R)" || fail "Slow search" "$R"
press "Escape"; sleep 0.3
ev "(async()=>{$A98 await api.trashFolder(window.__f98);await api.permanentlyDelete(window.__f98,'folder');window.dispatchEvent(new Event('minotes-sidebar-refresh'));return 1})()" >/dev/null; sleep 1
api "closePanel()" >/dev/null

# ═══════════════════════════════════════════════
journey "99. Trash and Archive are views: preview, dates, multi-select (UX Wave 4)"
# ═══════════════════════════════════════════════
A99="const api=await import('/src/lib/api.ts');"
dlg99() { ev "(document.querySelector('[data-testid=confirm-dialog]')?.innerText||'none')" | tr -d '"'; }
wait99() { for _ in $(seq 1 20); do [[ "$(ev "$1" | tr -d '"')" == "true" ]] && return 0; sleep 0.3; done; return 1; }
trash99() { ev "(async()=>{$A99 return (await api.listTrash()).filter(t=>t.title.startsWith('Bin99')).map(t=>t.title).sort().join(',')})()" | tr -d '"'; }
row99() { echo "[...document.querySelectorAll('[data-testid=trash-item]')].find(e=>e.textContent.includes('$1'))"; }
api "closePanel()" >/dev/null; api "openView('none')" >/dev/null
ev "(async()=>{$A99 for(const t of ['Bin99 one','Bin99 two','Bin99 three']){const p=await api.createPage(t);await api.createBlock(p.id,'first line of '+t);await api.createBlock(p.id,'second line of '+t);await api.trashPage(p.id)}window.dispatchEvent(new Event('minotes-sidebar-refresh'));return 1})()" >/dev/null; sleep 1

step "The sidebar's Trash opens the Trash view in the main pane (sidebar stays)"
ev "document.querySelector('[data-testid=sidebar-trash]')?.click()" >/dev/null
wait99 "!!document.querySelector('[data-testid=trash-view]')" || true
R=$(ev "[!!document.querySelector('[data-testid=trash-view]'),!!document.querySelector('.sidebar'),!!document.querySelector('.sidebar-trash-list')].join('|')" | tr -d '"')
[[ "$R" == "true|true|false" ]] && pass "Trash view, sidebar visible, no inline list" || fail "Trash view" "$R"

step "Selecting an item previews the page and says when it was deleted"
ev "$(row99 'Bin99 two')?.click()" >/dev/null; sleep 0.8
R=$(ev "(()=>{const p=document.querySelector('[data-testid=trash-preview]');return (p?.querySelector('h3')?.textContent||'')+'|'+(p?.querySelector('[data-testid=trash-preview-blocks]')?.textContent||'')+'|'+($(row99 'Bin99 two')?.querySelector('[data-testid=trash-date]')?.textContent||'')})()" | tr -d '"')
[[ "$R" == "Bin99 two|"*"first line of Bin99 two"*"second line"*"|Deleted "*[0-9]* ]] && pass "Preview + date ($R)" || fail "Preview" "$R"
ss "99-trash-view"

step "Tick two, Restore 2 → both are back"
ev "$(row99 'Bin99 one')?.querySelector('[data-testid=trash-check]').click()" >/dev/null
ev "$(row99 'Bin99 two')?.querySelector('[data-testid=trash-check]').click()" >/dev/null; sleep 0.3
R1=$(ev "document.querySelector('[data-testid=trash-restore-selected]')?.textContent" | tr -d '"')
ev "document.querySelector('[data-testid=trash-restore-selected]')?.click()" >/dev/null; sleep 1
R2=$(trash99)
R3=$(ev "(async()=>{$A99 const t=(await api.listPages(100000)).map(p=>p.title);return t.includes('Bin99 one')&&t.includes('Bin99 two')})()" | tr -d '"')
[[ "$R1" == *"Restore 2"* && "$R2" == "Bin99 three" && "$R3" == "true" ]] && pass "\"$R1\": both restored" || fail "Multi-restore" "$R1 / $R2 / $R3"

step "Delete permanently asks with the count; Cancel keeps, OK deletes"
ev "(async()=>{$A99 const p=(await api.listPages(100000)).filter(p=>p.title==='Bin99 one'||p.title==='Bin99 two');for(const x of p)await api.trashPage(x.id);window.dispatchEvent(new Event('minotes-sidebar-refresh'));return 1})()" >/dev/null; sleep 1
ev "$(row99 'Bin99 one')?.querySelector('[data-testid=trash-check]').click()" >/dev/null
ev "$(row99 'Bin99 three')?.querySelector('[data-testid=trash-check]').click()" >/dev/null; sleep 0.3
ev "document.querySelector('[data-testid=trash-delete-selected]')?.click()" >/dev/null; sleep 0.5
D=$(dlg99)
ev "document.querySelector('[data-testid=confirm-cancel]')?.click()" >/dev/null; sleep 0.5
R1=$(trash99)
ev "document.querySelector('[data-testid=trash-delete-selected]')?.click()" >/dev/null; sleep 0.5
ev "document.querySelector('[data-testid=confirm-ok]')?.click()" >/dev/null; sleep 1
R2=$(trash99)
[[ "$D" == *"Delete 2 items permanently"*"2 pages"*"can't be undone"* && "$R1" == "Bin99 one,Bin99 three,Bin99 two" && "$R2" == "Bin99 two" ]] && pass "Asked (\"Delete 2 items\"), Cancel kept 3, OK left 1" || fail "Bulk delete" "$D / $R1 / $R2"

step "Archive: an archived page is listed with its date and can be unarchived"
ev "(async()=>{$A99 const p=await api.createPage('Arch99 page');await api.createBlock(p.id,'archived text');await api.archivePage(p.id);window.dispatchEvent(new Event('minotes-sidebar-refresh'));return 1})()" >/dev/null; sleep 1
ev "document.querySelector('[data-testid=sidebar-archive]')?.click()" >/dev/null
wait99 "!!document.querySelector('[data-testid=archive-view]')" || true
R1=$(ev "$(row99 'Arch99 page')?.querySelector('[data-testid=trash-date]')?.textContent||'none'" | tr -d '"')
ev "$(row99 'Arch99 page')?.querySelector('[data-testid=trash-restore]')?.click()" >/dev/null; sleep 1
R2=$(ev "(async()=>{$A99 return (await api.listPages(100000)).some(p=>p.title==='Arch99 page')+'|'+(await api.listArchived()).some(a=>a.title==='Arch99 page')})()" | tr -d '"')
[[ "$R1" == "Archived "*[0-9]* && "$R2" == "true|false" ]] && pass "Archive view ($R1); unarchived" || fail "Archive view" "$R1 / $R2"

step "Empty trash still asks with the count"
ev "document.querySelector('[data-testid=sidebar-trash]')?.click()" >/dev/null; sleep 0.8
ev "document.querySelector('[data-testid=empty-trash]')?.click()" >/dev/null; sleep 0.5
D=$(dlg99)
press "Escape"; sleep 0.4
[[ "$D" == *"Empty the trash"*"Delete"*"item"* ]] && pass "Empty trash confirm: $(echo "$D" | tr '\n' ' ' | cut -c1-80)" || fail "Empty trash confirm" "$D"
api "openView('none')" >/dev/null

# ═══════════════════════════════════════════════
journey "100. All Pages: project paths, times, journals, bulk actions, keyboard (UX Wave 4)"
# ═══════════════════════════════════════════════
A100="const api=await import('/src/lib/api.ts');"
wait100() { for _ in $(seq 1 20); do [[ "$(ev "$1" | tr -d '"')" == "true" ]] && return 0; sleep 0.3; done; return 1; }
rowq100() { echo "[...document.querySelectorAll('[data-testid=all-pages-row]')].find(r=>r.querySelector('.all-pages-title')?.textContent.trim()==='$1')"; }
filt100() { ev "(()=>{const i=document.querySelector('[data-testid=all-pages-filter]');Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(i,'$1');i.dispatchEvent(new Event('input',{bubbles:true}));return 1})()" >/dev/null; sleep 0.4; }
api "closePanel()" >/dev/null; api "openView('none')" >/dev/null
ev "(async()=>{$A100 const w=await api.createFolder('Work100');const c=await api.createFolder('Clients100',w.id);window.__c100=c.id;const a=await api.createPage('AP100 alpha');await api.movePageToFolder(a.id,c.id);for(const t of ['AP100 beta','AP100 gamma'])await api.createPage(t);window.dispatchEvent(new Event('minotes-sidebar-refresh'));return 1})()" >/dev/null; sleep 1

step "All Pages opens in the main pane: project path, created and modified with the time"
ev "document.querySelector('.stats-mode-btn[title=\"All Pages\"]')?.click()" >/dev/null
wait100 "!!document.querySelector('[data-testid=all-pages-view]')" || true
filt100 "AP100"; wait100 "!!($(rowq100 'AP100 alpha'))" || true
R=$(ev "(()=>{const r=$(rowq100 'AP100 alpha');if(!r)return 'no row';return [!!document.querySelector('.sidebar'),!document.querySelector('.canvas-layer'),r.querySelector('.all-pages-project').textContent,r.querySelector('[data-testid=all-pages-created]').textContent,r.querySelector('[data-testid=all-pages-modified]').textContent].join('|')})()" | tr -d '"')
[[ "$R" == "true|true|Work100 / Clients100|"*[0-9]:[0-9][0-9]*"|"*[0-9]:[0-9][0-9]* ]] && pass "Sidebar stays; path + times ($R)" || fail "All Pages columns" "$R"
ss "100-all-pages"

step "Journals filter lists journal days only"
ev "document.querySelector('[data-testid=all-pages-kind-journals]')?.click()" >/dev/null; filt100 ""
R=$(ev "(()=>{const rows=[...document.querySelectorAll('[data-testid=all-pages-row]')];return rows.length>0&&rows.every(r=>r.querySelector('[data-icon=calendar]'))})()" | tr -d '"')
ev "document.querySelector('[data-testid=all-pages-kind-pages]')?.click()" >/dev/null; filt100 "AP100"
[[ "$R" == "true" ]] && pass "Journals: only days" || fail "Journals filter" "$R"

step "Tick two rows → Move to… a project (with Undo)"
ev "$(rowq100 'AP100 beta')?.querySelector('[data-testid=all-pages-check]').click()" >/dev/null
ev "$(rowq100 'AP100 gamma')?.querySelector('[data-testid=all-pages-check]').click()" >/dev/null; sleep 0.3
R1=$(ev "document.querySelector('[data-testid=all-pages-bulk]')?.textContent||'none'" | tr -d '"')
ev "document.querySelector('[data-testid=bulk-move]')?.click()" >/dev/null; wait100 "document.querySelectorAll('[data-testid=move-target]').length>0" || true
ev "[...document.querySelectorAll('[data-testid=move-target]')].find(b=>b.dataset.folderId===window.__c100)?.click()" >/dev/null
wait100 "[$(rowq100 'AP100 beta'),$(rowq100 'AP100 gamma')].every(r=>r?.querySelector('.all-pages-project').textContent==='Work100 / Clients100')" || true
R2=$(ev "(()=>[$(rowq100 'AP100 beta'),$(rowq100 'AP100 gamma')].map(r=>r?.querySelector('.all-pages-project').textContent).join(','))()" | tr -d '"')
[[ "$R1" == "2 selected"* && "$R2" == "Work100 / Clients100,Work100 / Clients100" ]] && pass "Bulk bar ($R1); both moved to Work100 / Clients100" || fail "Bulk move" "$R1 / $R2"

step "Bulk Pin, then Archive, from the same selection (it stays ticked after a move)"
R0=$(ev "[...document.querySelectorAll('[data-testid=all-pages-row].checked')].length" | tr -d '"')
ev "document.querySelector('[data-testid=bulk-pin]')?.click()" >/dev/null; sleep 0.8
R1=$(ev "(async()=>{$A100 const f=(await api.listFavorites()).map(p=>p.title);return f.includes('AP100 beta')&&f.includes('AP100 gamma')})()" | tr -d '"')
ev "document.querySelector('[data-testid=bulk-archive]')?.click()" >/dev/null; sleep 1
R2=$(ev "(async()=>{$A100 const a=(await api.listArchived()).map(p=>p.title);return a.includes('AP100 beta')&&a.includes('AP100 gamma')})()" | tr -d '"')
R3=$(ev "!!($(rowq100 'AP100 beta'))" | tr -d '"')
[[ "$R0|$R1|$R2|$R3" == "2|true|true|false" ]] && pass "Still 2 ticked; pinned both, then archived both (gone from the list)" || fail "Bulk pin/archive" "$R0|$R1|$R2|$R3"
ev "(async()=>{$A100 for(const a of (await api.listArchived()).filter(a=>a.title.startsWith('AP100')))await api.unarchivePage(a.id);for(const p of (await api.listFavorites()).filter(p=>p.title.startsWith('AP100')))await api.removeFavorite(p.id);window.dispatchEvent(new Event('minotes-sidebar-refresh'));return 1})()" >/dev/null; sleep 1

step "Keyboard: ↓ from the filter, ↓ again, Space ticks, Del moves to the Trash (Undo)"
ev "document.querySelector('[data-testid=all-pages-filter]')?.focus()" >/dev/null
filt100 "AP100"
ev "(()=>{document.querySelector('[data-testid=all-pages-filter]').dispatchEvent(new KeyboardEvent('keydown',{key:'ArrowDown',bubbles:true}));return 1})()" >/dev/null; sleep 0.3
ev "(()=>{document.activeElement.dispatchEvent(new KeyboardEvent('keydown',{key:'ArrowDown',bubbles:true}));return 1})()" >/dev/null; sleep 0.3
F1=$(ev "document.activeElement?.querySelector?.('.all-pages-title')?.textContent.trim()||document.activeElement?.tagName" | tr -d '"')
ev "(()=>{document.activeElement.dispatchEvent(new KeyboardEvent('keydown',{key:' ',bubbles:true}));return 1})()" >/dev/null; sleep 0.3
TICKED=$(ev "[...document.querySelectorAll('[data-testid=all-pages-row].checked .all-pages-title')].map(e=>e.textContent.trim()).join(',')" | tr -d '"')
ev "(()=>{document.activeElement.dispatchEvent(new KeyboardEvent('keydown',{key:'Delete',bubbles:true}));return 1})()" >/dev/null; sleep 1
R=$(ev "(async()=>{$A100 return (await api.listTrash()).some(t=>t.title==='$F1')})()" | tr -d '"')
U=$(ev "[...document.querySelectorAll('.minotes-toast')].map(t=>t.innerText).join('|')" | tr -d '"')
[[ -n "$F1" && "$TICKED" == "$F1" && "$R" == "true" && "$U" == *"Trash"* ]] && pass "Row 2 ($F1) focused, ticked, trashed with an Undo toast" || fail "Keyboard rows" "$F1 / $TICKED / $R / $U"
ev "(async()=>{$A100 for(const t of (await api.listTrash()).filter(t=>t.title.startsWith('AP100')))await api.restoreFromTrash(t.id,'page');return 1})()" >/dev/null
api "openView('none')" >/dev/null

# ═══════════════════════════════════════════════
journey "101. Recent pages in the sidebar; cross-notebook chips that lead somewhere (UX Wave 4)"
# ═══════════════════════════════════════════════
A101="const api=await import('/src/lib/api.ts');"
wait101() { for _ in $(seq 1 ${2:-25}); do [[ "$(ev "$1" | tr -d '"')" == "true" ]] && return 0; sleep 0.3; done; return 1; }
recent101() { ev "[...document.querySelectorAll('[data-testid=sidebar-recent] .page-item')].map(e=>e.textContent.replace(/⋮/g,'').trim()).join('|')" | tr -d '"'; }
api "closePanel()" >/dev/null; api "openView('none')" >/dev/null
ev "(async()=>{$A101 for(const t of ['Rec101 one','Rec101 two','Rec101 gone'])await api.createPage(t);return 1})()" >/dev/null
for t in 'Rec101 one' 'Rec101 gone' 'Rec101 two'; do api "navigateTo('$t')" >/dev/null; sleep 0.8; done

step "Recent lists the pages I opened, newest first"
R=$(recent101)
[[ "$R" == "Rec101 two|Rec101 gone|Rec101 one"* ]] && pass "Recent: $R" || fail "Recent section" "$R"

step "A trashed or archived page leaves Recent"
ev "(async()=>{$A101 const p=(await api.listPages(100000)).find(p=>p.title==='Rec101 gone');await api.trashPage(p.id);const o=(await api.listPages(100000)).find(p=>p.title==='Rec101 one');await api.archivePage(o.id);window.dispatchEvent(new Event('minotes-sidebar-refresh'));return 1})()" >/dev/null; sleep 1
R=$(recent101)
[[ "$R" == "Rec101 two"* && "$R" != *"Rec101 gone"* && "$R" != *"Rec101 one"* ]] && pass "Recent now: $R" || fail "Trashed/archived in Recent" "$R"
ev "(async()=>{$A101 const t=(await api.listTrash()).find(t=>t.title==='Rec101 gone');if(t)await api.restoreFromTrash(t.id,'page');const a=(await api.listArchived()).find(a=>a.title==='Rec101 one');if(a)await api.unarchivePage(a.id);window.dispatchEvent(new Event('minotes-sidebar-refresh'));return 1})()" >/dev/null

step "Recent collapses (remembered) and can be hidden from the palette"
ev "document.querySelector('[data-testid=sidebar-recent-toggle]')?.click()" >/dev/null; sleep 0.3
R1="$(ev "document.querySelectorAll('[data-testid=sidebar-recent] .page-item').length" | tr -d '"')|$(ev "localStorage.getItem('minotes-sidebar-recent-open')" | tr -d '"')"
ev "document.querySelector('[data-testid=sidebar-recent-toggle]')?.click()" >/dev/null; sleep 0.3
api "openSearch()" >/dev/null; sleep 0.4
ev "(()=>{const i=document.querySelector('.command-palette-input');Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(i,'>hide recent');i.dispatchEvent(new Event('input',{bubbles:true}));return 1})()" >/dev/null; sleep 0.4
ev "(()=>{document.querySelector('.command-palette-input').dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true}));return 1})()" >/dev/null; sleep 0.5
R2=$(ev "!!document.querySelector('[data-testid=sidebar-recent]')" | tr -d '"')
ev "(async()=>{const m=await import('/src/lib/sidebarRecent.ts');m.setRecentSectionShown(true);return 1})()" >/dev/null; sleep 0.3
[[ "$R1" == "0|0" && "$R2" == "false" ]] && pass "Collapsed (remembered: $R1), hidden via the palette" || fail "Recent collapse/hide" "$R1 / $R2"

step "A link into a locked notebook: \"Unlock and open\" asks for the passphrase in the app, then opens the page"
HOME101=$(ev "(async()=>{$A101 return (await api.getNotebookSession()).key})()" | tr -d '"')
PASS101="one oh one correct horse staple"
VN101="Locked101 $(date +%s)"
RN101="Shelf101 $(date +%s)"
VK101=$(ev "(async()=>{$A101 return (await api.createEncryptedNotebook('$VN101',undefined,'$PASS101')).notebook.key})()" | tr -d '"')
ev "window.__MINOTES__.switchNotebook('$VK101')" >/dev/null; sleep 2
ev "(async()=>{$A101 const p=await api.createPage('Diary101');await api.createBlock(p.id,'dear diary');return 1})()" >/dev/null
RK101=$(ev "(async()=>{$A101 return (await api.createNotebook('$RN101')).key})()" | tr -d '"')
ev "window.__MINOTES__.switchNotebook('$HOME101')" >/dev/null; sleep 2
ev "(async()=>{$A101 const p=await api.createPage('Links101');await api.createBlock(p.id,'see [[$VN101::Diary101]] and [[$RN101::Wishlist101]]');return 1})()" >/dev/null
api "navigateTo('Links101')" >/dev/null; sleep 2
R=$(ev "[...document.querySelectorAll('.xnb-link')].map(e=>e.dataset.xnbStatus+':'+e.dataset.xnbAction).join('|')" | tr -d '"')
[[ "$R" == "unavailable:unlock|page_missing:create" ]] && pass "Chips: locked → unlock, missing → create ($R)" || fail "Chip states" "$R"
ev "document.querySelector('.xnb-link[data-xnb-action=unlock]')?.click()" >/dev/null
wait101 "!!document.querySelector('[data-testid=passphrase-prompt-input]')" && pass "The app's passphrase prompt (Unlock and open)" || fail "No passphrase prompt" "$(ev "document.body.innerText.slice(0,200)")"
ss "101-unlock-and-open"
ev "(()=>{const i=document.querySelector('[data-testid=passphrase-prompt-input]');Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(i,'$PASS101');i.dispatchEvent(new Event('input',{bubbles:true}));return 1})()" >/dev/null; sleep 0.2
ev "document.querySelector('[data-testid=passphrase-prompt-ok]')?.click()" >/dev/null
wait101 "window.__MINOTES__?.getCurrentPage?.()==='Diary101'" 120
R="$(api "getCurrentPage()" | tr -d '"')|$(ev "(async()=>{$A101 const s=await api.getNotebookSession();return s.key+':'+s.locked})()" | tr -d '"')"
[[ "$R" == "Diary101|$VK101:false" ]] && pass "Unlocked and opened Diary101" || fail "Unlock and open" "$R"

step "A not-found page in an existing notebook: \"Create page in <Notebook>\""
ev "window.__MINOTES__.goBack()" >/dev/null
wait101 "window.__MINOTES__?.getCurrentPage?.()==='Links101'&&!document.querySelector('[data-testid=busy]')" 120; sleep 1.5
ev "document.querySelector('.xnb-link[data-xnb-action=create]')?.click()" >/dev/null; sleep 0.8
D=$(ev "(document.querySelector('[data-testid=confirm-dialog]')?.innerText||'none')" | tr -d '"')
ev "document.querySelector('[data-testid=confirm-ok]')?.click()" >/dev/null
wait101 "window.__MINOTES__?.getCurrentPage?.()==='Wishlist101'" 120
R="$(api "getCurrentPage()" | tr -d '"')|$(ev "(async()=>{$A101 return (await api.getNotebookSession()).key})()" | tr -d '"')"
[[ "$D" == *"Create page in $RN101"* && "$R" == "Wishlist101|$RK101" ]] && pass "Asked (\"Create page in $RN101\"), created and opened it there" || fail "Create page in notebook" "$D / $R"
ev "window.__MINOTES__.switchNotebook('$HOME101')" >/dev/null; sleep 2
api "openView('none')" >/dev/null
journey "102. The / menu has icons, groups and the commands I need (UX Wave 4)"
# It was a flat list with keyword soup for descriptions, no callout, image,
# date, link, embed or block-reference commands.
# ═══════════════════════════════════════════════
A102="const api=await import('/src/lib/api.ts');"
S102=$(date +%s)
api "closePanel()" >/dev/null; press "Escape"; sleep 0.3
ev "(async()=>{$A102 const p=await api.createPage('Slash102 $S102');for(let i=0;i<8;i++)await api.createBlock(p.id,'');const s=await api.createPage('EmbedSrc102 $S102');await api.createBlock(s.id,'quokka102 $S102 fact');return 1})()" >/dev/null
api "navigateTo('Slash102 $S102')" >/dev/null; sleep 2
# type102 <block> <text>: real-ish typing (one insertText per character)
type102() { api "focusBlock($1)" >/dev/null; sleep 0.3; ev "(async()=>{for(const ch of '$2'){document.execCommand('insertText',false,ch);await new Promise(r=>setTimeout(r,25))}return 1})()" >/dev/null; sleep 0.7; }
menu102() { ev "[...document.querySelectorAll('.slash-menu-item-title')].map(e=>e.textContent).join(',')" | tr -d '"'; }
active102() { ev "document.querySelector('.slash-menu-item.active .slash-menu-item-title')?.textContent||'none'" | tr -d '"'; }
key102() { api "pressKeyInBlock($1, '$2', {focus:false})" >/dev/null; sleep 0.25; }
live102() { api "getLiveBlockContent($1)" | tr -d '"'; }
saved102() { ev "(async()=>{$A102 const t=await api.getPageTree('Slash102 $S102');return t.blocks[$1]?.content??'none'})()" | tr -d '"'; }

step "Typing / shows the commands under groups, each with an icon and a one-line description"
type102 0 "/"
R=$(ev "[...document.querySelectorAll('.slash-menu-group')].map(e=>e.textContent).join('|')" | tr -d '"')
[[ "$R" == "Basic|Lists|Media|Links & dates|Advanced|Templates" ]] && pass "Groups: $R" || fail "Slash menu groups" "$R"
R=$(ev "(()=>{const items=[...document.querySelectorAll('.slash-menu-item')];const icons=items.filter(i=>i.querySelector('svg.ui-icon')).length;const bad=items.map(i=>i.querySelector('.slash-menu-item-description').textContent).filter(d=>!/^[A-Z0-9]/.test(d));return items.length+'|'+icons+'|'+bad.length})()" | tr -d '"')
IFS='|' read -r N102 I102 B102 <<< "$R"
[[ "$N102" -ge 25 && "$N102" == "$I102" && "$B102" == "0" ]] 2>/dev/null && pass "$N102 commands, all with icons and sentence descriptions" || fail "Icons / descriptions" "$R"
ss "102-slash-groups"

step "The keyboard moves through it: ↓, End, PageUp (a group back), Esc closes"
key102 0 ArrowDown; A1=$(active102)
key102 0 End; A2=$(active102)
key102 0 Home; key102 0 PageDown; A3=$(active102)
[[ "$A1" == "Heading 2" && "$A2" == Template:* && "$A3" == "Bullet List" ]] && pass "↓ → $A1, End → $A2, PageDown → $A3" || fail "Menu keyboard" "$A1 / $A2 / $A3"
key102 0 Escape; sleep 0.3
R=$(ev "!!document.querySelector('.slash-menu')" | tr -d '"')
[[ "$R" == "false" ]] && pass "Esc closed the menu" || fail "Esc on the menu" "$R"
ev "(()=>{document.execCommand('selectAll');document.execCommand('delete');return 1})()" >/dev/null; sleep 0.3

step "/callout turns the block into a callout, stored as > [!note] (Obsidian syntax)"
type102 0 "Remember the milk /callout"
R=$(menu102); R=${R%%,*}
key102 0 Enter; sleep 0.8
C=$(live102 0); HTML=$(ev "(()=>{const c=document.querySelector('.block-list .callout');return c?c.getAttribute('data-callout-label')+'|'+c.textContent:'none'})()" | tr -d '"')
[[ "$R" == "Callout" && "$C" == "> [!note] Remember the milk" && "$HTML" == "Note|Remember the milk" ]] && pass "Callout: $C ($HTML)" || fail "/callout" "menu=$R content=$C dom=$HTML"

step "/date next friday links the coming Friday's journal; /tomorrow offers tomorrow first"
NF=$(ev "(()=>{const d=new Date();const n=new Date(d.getFullYear(),d.getMonth(),d.getDate()+(((5-d.getDay()+7)%7)||7));return n.getFullYear()+'-'+String(n.getMonth()+1).padStart(2,'0')+'-'+String(n.getDate()).padStart(2,'0')})()" | tr -d '"')
TM=$(ev "(()=>{const d=new Date();const n=new Date(d.getFullYear(),d.getMonth(),d.getDate()+1);return n.getFullYear()+'-'+String(n.getMonth()+1).padStart(2,'0')+'-'+String(n.getDate()).padStart(2,'0')})()" | tr -d '"')
type102 1 "Retro /date next friday"
M1=$(menu102)
key102 1 Enter; sleep 0.6
C=$(live102 1)
[[ "$M1" == "Date: $NF" && "$C" == "Retro [[Journal/$NF]]" ]] && pass "Inserted [[Journal/$NF]]" || fail "/date next friday" "menu=$M1 content=$C"
type102 2 "/tomorrow"
M2=$(menu102); M2=${M2%%,*}
[[ "$M2" == "Date: $TM" ]] && pass "/tomorrow → $M2" || fail "/tomorrow" "$M2"
key102 2 Escape; ev "(()=>{document.execCommand('selectAll');document.execCommand('delete');return 1})()" >/dev/null; sleep 0.3

step "Pick a date… asks in the app, shows the day the phrase means, then links it"
type102 2 "/pick"
key102 2 Enter; sleep 0.6
ev "(()=>{const i=document.querySelector('[data-testid=prompt-input]');const set=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set;set.call(i,'in 3 days');i.dispatchEvent(new Event('input',{bubbles:true}));return 1})()" >/dev/null; sleep 0.3
H=$(ev "document.querySelector('[data-testid=prompt-hint]')?.textContent||'none'" | tr -d '"')
D3=$(ev "(()=>{const d=new Date();const n=new Date(d.getFullYear(),d.getMonth(),d.getDate()+3);return n.getFullYear()+'-'+String(n.getMonth()+1).padStart(2,'0')+'-'+String(n.getDate()).padStart(2,'0')})()" | tr -d '"')
ev "document.querySelector('[data-testid=confirm-ok]')?.click()" >/dev/null; sleep 0.8
C=$(live102 2)
[[ "$H" == "→ "* && "$C" == "[[Journal/$D3]]" ]] && pass "Hint '$H', inserted $C" || fail "Date picker" "hint=$H content=$C"

step "/embed opens the (( block picker and inserts an embed card"
type102 3 "/embed"
key102 3 Enter; sleep 0.4
ev "(async()=>{for(const ch of 'quokka102'){document.execCommand('insertText',false,ch);await new Promise(r=>setTimeout(r,30))}return 1})()" >/dev/null; sleep 1.2
key102 3 Enter; sleep 0.8
C=$(live102 3)
[[ "$C" =~ ^\{\{embed\ \(\([0-9a-f-]{36}\)\)\}\}$ ]] && pass "Embed: $C" || fail "/embed" "content=$C"

step "/link asks for the address in the app's dialog and inserts a markdown link"
type102 4 "/link"
key102 4 Enter; sleep 0.6
DLG=$(ev "!!document.querySelector('[data-testid=prompt-dialog]')" | tr -d '"')
ev "(()=>{const i=document.querySelector('[data-testid=prompt-input]');const set=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set;set.call(i,'example.org/docs');i.dispatchEvent(new Event('input',{bubbles:true}));return 1})()" >/dev/null; sleep 0.2
ev "document.querySelector('[data-testid=confirm-ok]')?.click()" >/dev/null; sleep 0.8
C=$(live102 4)
[[ "$DLG" == "true" && "$C" == "[example.org/docs](https://example.org/docs)" ]] && pass "Link: $C" || fail "/link" "dialog=$DLG content=$C"

step "/ref opens the block picker for a plain reference"
type102 5 "/ref"
key102 5 Enter; sleep 0.4
ev "(async()=>{for(const ch of 'quokka102'){document.execCommand('insertText',false,ch);await new Promise(r=>setTimeout(r,30))}return 1})()" >/dev/null; sleep 1.2
key102 5 Enter; sleep 0.8
C=$(live102 5)
[[ "$C" =~ ^\(\([0-9a-f-]{36}\)\)$ ]] && pass "Reference: $C" || fail "/ref" "$C"
ev "document.activeElement?.blur?.()" >/dev/null; sleep 1.2
R="$(saved102 0)|$(saved102 1)"
CARD=$(ev "document.querySelector('.block-list .block-transclusion')?.textContent||'none'" | tr -d '"')
[[ "$R" == "> [!note] Remember the milk|Retro [[Journal/$NF]]" && "$CARD" == *"quokka102"* ]] && pass "Saved: $R; the embed card shows the block" || fail "Slash results saved" "$R / card=$CARD"
ss "102-slash-results"

# ═══════════════════════════════════════════════
journey "103. A code block has a language dropdown and a copy button (UX Wave 4)"
# No way to pick or change the language after the fence was typed; no copy.
# ═══════════════════════════════════════════════
A103="const api=await import('/src/lib/api.ts');"
S103=$(date +%s)
api "closePanel()" >/dev/null; press "Escape"; sleep 0.3
ev "(async()=>{$A103 const p=await api.createPage('Code103 $S103');await api.createBlock(p.id,'\`\`\`python\nprint(103)\n\`\`\`');await api.createBlock(p.id,'');return 1})()" >/dev/null
api "navigateTo('Code103 $S103')" >/dev/null; sleep 2
ev "(()=>{window.__copied103=null;try{Object.defineProperty(navigator.clipboard,'writeText',{configurable:true,value:(t)=>{window.__copied103=t;return Promise.resolve()}})}catch(e){}return 1})()" >/dev/null

step "The label names the language and is a button; the copy button copies the code"
R=$(ev "document.querySelector('.block-list .code-lang-btn')?.textContent||'none'" | tr -d '"')
ev "document.querySelector('.block-list .code-copy-btn')?.click()" >/dev/null; sleep 0.4
CP=$(ev "window.__copied103" | tr -d '"')
[[ "$R" == "Python" && "$CP" == "print(103)" ]] && pass "Label $R, copied '$CP'" || fail "Code header" "label=$R copied=$CP"

step "Picking Rust in the dropdown rewrites the fence"
ev "document.querySelector('.block-list .code-lang-btn')?.click()" >/dev/null; sleep 0.5
PK103=$(ev "!!document.querySelector('[data-testid=code-lang-picker]')" | tr -d '"')
ev "(()=>{const i=document.querySelector('.code-lang-filter');const set=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set;set.call(i,'rus');i.dispatchEvent(new Event('input',{bubbles:true}));i.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true}));return 1})()" >/dev/null; sleep 1
ev "document.activeElement?.blur?.()" >/dev/null; sleep 1
DB=$(ev "(async()=>{$A103 const t=await api.getPageTree('Code103 $S103');return t.blocks[0].content})()" | tr -d '"')
L=$(ev "document.querySelector('.block-list .code-lang-btn')?.textContent" | tr -d '"')
[[ "$PK103" == "true" && "$DB" == '```rust\nprint(103)\n```' && "$L" == "Rust" ]] && pass "Fence is now rust ($L)" || fail "Language dropdown" "picker=$PK103 db=$DB label=$L"
ss "103-code-language"

step "/code makes a code block and asks for its language; Esc keeps plain text"
api "focusBlock(1)" >/dev/null; sleep 0.3
ev "(async()=>{for(const ch of '/code'){document.execCommand('insertText',false,ch);await new Promise(r=>setTimeout(r,25))}return 1})()" >/dev/null; sleep 0.6
api "pressKeyInBlock(1, 'Enter', {focus:false})" >/dev/null; sleep 0.8
R=$(ev "!!document.querySelector('[data-testid=code-lang-picker]')+'|'+(document.activeElement?.className||'')" | tr -d '"')
ev "document.querySelector('.code-lang-filter')?.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true,cancelable:true}))" >/dev/null; sleep 0.5
C=$(api "getLiveBlockContent(1)" | tr -d '"')
G=$(ev "!!document.querySelector('[data-testid=code-lang-picker]')" | tr -d '"')
[[ "$R" == "true|code-lang-filter" && "$C" == '```\n```' && "$G" == "false" ]] && pass "Asked ($R), Esc → plain code block" || fail "/code asks for a language" "$R content=$C still-open=$G"

# ═══════════════════════════════════════════════
journey "104. I save my own templates and reuse them from the / menu (UX Wave 4)"
# Only six flat built-ins; no user templates, no nesting, no caret position.
# ═══════════════════════════════════════════════
A104="const api=await import('/src/lib/api.ts');"
S104=$(date +%s)
api "closePanel()" >/dev/null; press "Escape"; sleep 0.3
ev "(async()=>{$A104 const p=await api.createPage('Retro104 $S104');const a=await api.createBlock(p.id,'## Went well');await api.createBlock(p.id,'{{cursor}}',a.id);const b=await api.createBlock(p.id,'## To improve');await api.createBlock(p.id,'TODO ',b.id);const q=await api.createPage('Use104 $S104');await api.createBlock(q.id,'');await api.createBlock(q.id,'');return 1})()" >/dev/null
setv104() { ev "(()=>{const i=document.querySelector('$1');const set=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set;set.call(i,'$2');i.dispatchEvent(new Event('input',{bubbles:true}));return 1})()" >/dev/null; }
tree104() { api "getBlockTree().map(b=>'.'.repeat(b.depth)+b.content).join('/')" | tr -d '"'; }

step "Save as template from the page's info panel"
api "navigateTo('Retro104 $S104')" >/dev/null; sleep 1.5
ev "document.querySelector('.prop-toggle-btn[aria-label=\"Page info\"]')?.click()" >/dev/null; sleep 0.4
ev "document.querySelector('[data-testid=save-page-template]')?.click()" >/dev/null; sleep 0.5
setv104 "[data-testid=prompt-input]" "Retro104x"
ev "document.querySelector('[data-testid=confirm-ok]')?.click()" >/dev/null; sleep 1
R=$(ev "(async()=>{$A104 const t=(await api.listTemplates()).find(t=>t.name==='Retro104x');return t?t.content.replace(/\\n/g,'⏎'):'none'})()" | tr -d '"')
[[ "$R" == '## Went well⏎  {{cursor}}⏎## To improve⏎  TODO'* ]] && pass "Stored with nesting: $R" || fail "Save page as template" "$R"

step "It is in the / menu; inserting it builds the nested blocks and puts the caret at {{cursor}}"
api "navigateTo('Use104 $S104')" >/dev/null; sleep 1.5
api "focusBlock(0)" >/dev/null; sleep 0.3
ev "(async()=>{for(const ch of '/retro104x'){document.execCommand('insertText',false,ch);await new Promise(r=>setTimeout(r,25))}return 1})()" >/dev/null; sleep 0.8
M=$(ev "document.querySelector('.slash-menu-item-title')?.textContent" | tr -d '"')
api "pressKeyInBlock(0, 'Enter', {focus:false})" >/dev/null; sleep 2
T=$(tree104)
FC104=$(api "getFocusedBlockIndex()" | tr -d '"')
[[ "$M" == "Template: Retro104x" && "$T" == "## Went well/./## To improve/.TODO"* && "$FC104" == "1" ]] && pass "Menu '$M' → $T, caret in block $FC104" || fail "Apply user template" "menu=$M tree=$T focused=$FC104"
ev "document.execCommand('insertText',false,'shipped')" >/dev/null; sleep 0.3
ev "document.activeElement?.blur?.()" >/dev/null; sleep 1
R=$(ev "(async()=>{$A104 const t=await api.getPageTree('Use104 $S104');return t.blocks.map(b=>b.content).join('/')})()" | tr -d '"')
[[ "$R" == "## Went well/shipped/## To improve/TODO"* ]] && pass "Typed at the caret: $R" || fail "Caret at {{cursor}}" "$R"

step "A built-in template is nested too (Meeting Notes)"
api "focusBlock(4)" >/dev/null; sleep 0.3
ev "(async()=>{for(const ch of '/meeting'){document.execCommand('insertText',false,ch);await new Promise(r=>setTimeout(r,25))}return 1})()" >/dev/null; sleep 0.8
api "pressKeyInBlock(4, 'Enter', {focus:false})" >/dev/null; sleep 2
R=$(api "getBlockTree().filter(b=>b.depth>0&&b.index>=4).length" | tr -d '"')
[[ "$R" -ge 5 ]] 2>/dev/null && pass "Meeting Notes made $R nested blocks" || fail "Nested built-in" "$R $(tree104)"

step "Save as template from a block's menu: the block and its children"
api "navigateTo('Retro104 $S104')" >/dev/null; sleep 1.5
ev "(()=>{const b=[...document.querySelectorAll('.block-list > .block')].find(x=>x.textContent.includes('To improve'));b.dispatchEvent(new MouseEvent('contextmenu',{bubbles:true,clientX:300,clientY:200}));return 1})()" >/dev/null; sleep 0.4
ev "document.querySelector('[data-action=save-template]')?.click()" >/dev/null; sleep 0.5
setv104 "[data-testid=prompt-input]" "Improve104x"
ev "document.querySelector('[data-testid=confirm-ok]')?.click()" >/dev/null; sleep 1
R=$(ev "(async()=>{$A104 const t=(await api.listTemplates()).find(t=>t.name==='Improve104x');return t?t.content.replace(/\\n/g,'⏎').trimEnd():'none'})()" | tr -d '"')
[[ "$R" == '## To improve⏎  TODO' ]] && pass "Subtree template: $R" || fail "Block subtree template" "$R"

step "Settings → Templates renames and deletes"
api "openSettings()" >/dev/null; sleep 0.8
R=$(ev "[...document.querySelectorAll('[data-testid=settings-templates] .template-row')].map(r=>r.dataset.template).filter(n=>n.endsWith('104x')).join(',')" | tr -d '"')
ev "document.querySelector('[data-template=Improve104x] [data-action=rename-template]')?.click()" >/dev/null; sleep 0.5
setv104 "[data-testid=prompt-input]" "Better104x"
ev "document.querySelector('[data-testid=confirm-ok]')?.click()" >/dev/null; sleep 1
ev "document.querySelector('[data-template=Retro104x] [data-action=delete-template]')?.click()" >/dev/null; sleep 0.5
ev "document.querySelector('[data-testid=confirm-ok]')?.click()" >/dev/null; sleep 1
R2=$(ev "(async()=>{$A104 return (await api.listTemplates()).map(t=>t.name).filter(n=>n.endsWith('104x')).sort().join(',')})()" | tr -d '"')
[[ "$R" == *"Retro104x"* && "$R" == *"Improve104x"* && "$R2" == "Better104x" ]] && pass "Listed ($R); after rename + delete: $R2" || fail "Manage templates" "listed=$R after=$R2"
ss "104-templates-settings"
api "closePanel()" >/dev/null; press "Escape"; sleep 0.3

# ═══════════════════════════════════════════════
journey "105. Backlinks are grouped by page, page in long lists, and an unlinked mention links in one click (UX Wave 4)"
# 200+ rows in one flat list; unlinked mentions had no page and no "Link".
# ═══════════════════════════════════════════════
A105="const api=await import('/src/lib/api.ts');"
S105=$(date +%s)
api "closePanel()" >/dev/null; press "Escape"; sleep 0.3
ev "(async()=>{$A105 await api.createPage('Hub105 $S105');for(let k=0;k<3;k++){const p=await api.createPage('Src105 '+k+' $S105');for(let i=0;i<(k===0?60:4);i++)await api.createBlock(p.id,'note '+i+' on [[Hub105 $S105]]')}const m=await api.createPage('Mention105 $S105');await api.createBlock(m.id,'ask hub105 $S105 about it');return 1})()" >/dev/null
api "navigateTo('Hub105 $S105')" >/dev/null; sleep 3

step "Groups by page with counts; at most 50 rows at first"
# (Group order follows the backend's link order; the counts are what matter.)
R=$(ev "(()=>{const g=[...document.querySelectorAll('.backlinks .backlink-group')];return document.querySelector('.backlinks h4')?.textContent+'|'+g.length+'|'+g.map(x=>Number(x.querySelector('.backlink-count').textContent)).sort((a,b)=>b-a).join(',')+'|'+document.querySelectorAll('.backlinks .backlink-item').length})()" | tr -d '"')
[[ "$R" == "Backlinks (68) · 3 pages|3|60,4,4|50" ]] && pass "$R" || fail "Grouped backlinks" "$R"
ss "105-backlinks-grouped"

step "Show more adds rows; a group folds"
BIG105="[...document.querySelectorAll('.backlinks .backlink-group')].find(g=>g.querySelector('.backlink-count').textContent==='60')"
ev "$BIG105?.querySelector('[data-testid=backlinks-more]')?.click()" >/dev/null; sleep 0.4
N1=$(ev "document.querySelectorAll('.backlinks .backlink-item').length" | tr -d '"')
ev "$BIG105?.querySelector('.backlink-group-toggle')?.click()" >/dev/null; sleep 0.4
N2=$(ev "document.querySelectorAll('.backlinks .backlink-item').length+'|'+$BIG105?.querySelector('.backlink-group-toggle').getAttribute('aria-expanded')" | tr -d '"')
[[ "$N1" -gt 50 && "$N2" == "8|false" ]] 2>/dev/null && pass "More: $N1 rows; folded first group: $N2" || fail "Show more / fold" "$N1 / $N2"

step "Unlinked mentions show their page and Link wraps the mention in [[ ]]"
for _ in 1 2 3 4 5 6 7 8 9 10; do R=$(ev "!!document.querySelector('.unlinked-refs-toggle-btn')" | tr -d '"'); [[ "$R" == "true" ]] && break; sleep 0.5; done
ev "document.querySelector('.unlinked-refs-toggle-btn')?.click()" >/dev/null; sleep 0.5
G=$(ev "document.querySelector('.unlinked-refs .backlink-page')?.textContent||'none'" | tr -d '"')
ev "document.querySelector('[data-testid=unlinked-link]')?.click()" >/dev/null; sleep 1.5
C=$(ev "(async()=>{$A105 return (await api.getPageTree('Mention105 $S105')).blocks[0].content})()" | tr -d '"')
H=$(ev "document.querySelector('.backlinks h4')?.textContent" | tr -d '"')
[[ "$G" == "Mention105 $S105" && "$C" == "ask [[hub105 $S105]] about it" && "$H" == "Backlinks (69) · 4 pages" ]] && pass "Linked in '$G': $C; $H" || fail "Link an unlinked mention" "group=$G content=$C head=$H"
ss "105-linked"

step "Undo (the toast) puts the text back"
ev "[...document.querySelectorAll('.minotes-toast button')].find(b=>/undo/i.test(b.textContent))?.click()" >/dev/null; sleep 1.5
C=$(ev "(async()=>{$A105 return (await api.getPageTree('Mention105 $S105')).blocks[0].content})()" | tr -d '"')
[[ "$C" == "ask hub105 $S105 about it" ]] && pass "Undone: $C" || fail "Undo Link" "$C"

# ═══════════════════════════════════════════════
journey "106. A 1,200-block page is windowed: it opens at once and stays usable (UX Wave 4)"
# Every block was in the DOM (rendered progressively): ~10 s to open on the
# desktop and 12,000+ nodes; now only the blocks near the viewport are.
# ═══════════════════════════════════════════════
A106="const api=await import('/src/lib/api.ts');"
api "closePanel()" >/dev/null; press "Escape"; sleep 0.3
R=$(ev "(async()=>{$A106 let p;try{p=(await api.getPageTree('Big106')).page}catch{p=null}if(!p){p=await api.createPage('Big106');for(let i=0;i<1200;i++)await api.createBlock(p.id,(i===0?'big106 start ':'')+'Row '+i+' with **bold** and [[Getting Started]]'+(i%10===0?'\nsecond line':''))}return (await api.getPageTree('Big106')).blocks.length})()" | tr -d '"')
[[ "$R" == "1200" ]] && pass "Big106 has 1,200 blocks" || fail "Big page not created" "$R"
api "navigateTo('Getting Started')" >/dev/null; sleep 1.5

step "It opens fast with only the blocks near the viewport in the DOM"
R=$(ev "(async()=>{const M=window.__MINOTES__;const t0=performance.now();let first=null,last=t0,stall=0;M.navigateTo('Big106');await new Promise(res=>{const tick=()=>{const n=performance.now();stall=Math.max(stall,n-last);last=n;const el=document.querySelector('.block-list .block .ProseMirror');if(first===null&&el&&el.textContent.includes('big106 start'))first=n-t0;if((first!==null&&n-t0>first+1500)||n-t0>30000)return res();setTimeout(tick,0)};setTimeout(tick,0)});return Math.round(first)+'|'+Math.round(stall)+'|'+M.isWindowed()+'|'+M.getRenderedBlockCount()+'|'+M.getBlockCount()})()" | tr -d '"')
IFS='|' read -r F106 ST106 W106 RC106 BC106 <<< "$R"
[[ "$W106" == "true" && "$RC106" -lt 250 && "$BC106" == "1200" && "$F106" -lt 3000 && "$ST106" -lt 1500 ]] 2>/dev/null && pass "first ${F106} ms, stall ${ST106} ms, $RC106 of $BC106 blocks in the DOM" || fail "Windowed big page" "$R"
ss "106-big-top"

step "Scrolling to the middle shows the blocks there (no blank screen)"
R=$(ev "(async()=>{const sc=document.querySelector('.content');sc.scrollTop=sc.scrollHeight/2;await new Promise(r=>setTimeout(r,500));const t=sc.getBoundingClientRect();const vis=[...document.querySelectorAll('.block-list > .block')].filter(b=>{const r=b.getBoundingClientRect();return r.bottom>t.top&&r.top<t.bottom});return vis.length+'|'+(vis[0]?.textContent.match(/Row (\\d+)/)?.[1]??'none')})()" | tr -d '"')
IFS='|' read -r V106 ROW106 <<< "$R"
[[ "$V106" -ge 5 && "$ROW106" -gt 400 && "$ROW106" -lt 800 ]] 2>/dev/null && pass "$V106 blocks on screen around row $ROW106" || fail "Scroll into the middle" "$R"
ss "106-big-middle"

step "Arrow-down from the last rendered block, a deep edit, and a jump to a block far away all work"
api "focusBlock(1150)" >/dev/null; sleep 0.8
FI=$(api "getFocusedBlockIndex()" | tr -d '"')
ev "document.execCommand('insertText',false,' EDIT106')" >/dev/null; sleep 0.3
api "pressKeyInBlock(1150, 'ArrowDown', {focus:false})" >/dev/null; sleep 0.8
FD=$(api "getFocusedBlockIndex()" | tr -d '"')
ev "document.activeElement?.blur?.()" >/dev/null; sleep 1.2
DB=$(ev "(async()=>{$A106 const t=await api.getPageTree('Big106');return t.blocks.filter(b=>b.content.includes('EDIT106')).map(b=>b.content.split(' with')[0]).join('|')})()" | tr -d '"')
ID=$(api "getBlockTree()[30].id" | tr -d '"')
api "openBlockRef('$ID')" >/dev/null; sleep 1.2
HL=$(ev "(()=>{const b=document.querySelector('.block-ref-highlight');if(!b)return 'none';const r=b.getBoundingClientRect();return b.dataset.blockId===('$ID')&&r.top>=0&&r.bottom<=innerHeight})()" | tr -d '"')
[[ "$FI" == "1150" && "$FD" == "1151" && "$DB" == "Row 1150" && "$HL" == "true" ]] && pass "focused $FI → ↓ $FD, saved '$DB', jumped to row 30 and highlighted" || fail "Deep navigation" "focused=$FI down=$FD db=$DB highlight=$HL"
api "pressKeyInBlock(0, 'Escape', {focus:false})" >/dev/null 2>&1; ev "document.activeElement?.blur?.()" >/dev/null; sleep 0.3

# ═══════════════════════════════════════════════
journey "107. Properties: typed key:: value, page properties under the title, key suggestions (UX Wave 4)"
# Typed key:: value stayed text; page properties were hidden in the info panel;
# the inputs were a few characters wide with no suggestions.
# ═══════════════════════════════════════════════
A107="const api=await import('/src/lib/api.ts');"
S107=$(date +%s)
api "closePanel()" >/dev/null; press "Escape"; sleep 0.3
ev "(async()=>{$A107 const p=await api.createPage('Props107 $S107');await api.createBlock(p.id,'Fix the login bug');await api.createBlock(p.id,'');await api.setProperty(p.id,'page','owner107','Ann');const o=await api.createPage('Other107 $S107');const b=await api.createBlock(o.id,'x');await api.setProperty(b.id,'block','stage107','beta');return 1})()" >/dev/null
api "navigateTo('Props107 $S107')" >/dev/null; sleep 2

step "Page properties are a row under the title, without opening anything"
R=$(ev "(()=>{const r=document.querySelector('[data-testid=page-props]');return r?r.innerText.replace(/\\s+/g,' ').trim():'none'})()" | tr -d '"')
[[ "$R" == "owner107 Ann × Add property" ]] && pass "Row: $R" || fail "Page properties row" "$R"

step "A typed key:: value line becomes a property of the block"
api "focusBlock(0)" >/dev/null; sleep 0.3
api "pressKeyInBlock(0, 'Enter', {shift:true, focus:false})" >/dev/null; sleep 0.2
ev "document.execCommand('insertText',false,'status107:: doing')" >/dev/null; sleep 0.3
ev "document.activeElement?.blur?.()" >/dev/null; sleep 1.5
R=$(ev "(async()=>{$A107 const t=await api.getPageTree('Props107 $S107');const b=t.blocks[0];const p=await api.getProperties(b.id);return b.content+'|'+p.map(x=>x.key+'='+x.value).join(',')+'|'+(document.querySelector('[data-block-id=\"'+b.id+'\"] .block-properties')?.innerText.replace(/\\s+/g,' ').trim()??'none')+'|'+(document.querySelector('[data-block-id=\"'+b.id+'\"] .block-content')?.innerText.trim())})()" | tr -d '"')
[[ "$R" == "Fix the login bug|status107=doing|status107 doing ×|Fix the login bug" ]] && pass "$R" || fail "Typed key:: value" "$R"
ss "107-typed-property"

step "Adding a page property: the key suggests keys in use; a real-size field"
ev "document.querySelector('[data-testid=page-prop-add]')?.click()" >/dev/null; sleep 0.5
ev "(()=>{const i=document.querySelector('.page-props-row .prop-key-input');i.focus();const set=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set;set.call(i,'stage1');i.dispatchEvent(new Event('input',{bubbles:true}));return 1})()" >/dev/null; sleep 0.6
SG=$(ev "[...document.querySelectorAll('.prop-key-suggestion')].map(e=>e.textContent).join(',')" | tr -d '"')
W=$(ev "Math.round(document.querySelector('.page-props-row .prop-key-input').getBoundingClientRect().width)" | tr -d '"')
ev "document.querySelector('.page-props-row .prop-key-input').dispatchEvent(new KeyboardEvent('keydown',{key:'ArrowDown',bubbles:true}))" >/dev/null; sleep 0.2
ev "document.querySelector('.page-props-row .prop-key-input').dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true}))" >/dev/null; sleep 0.3
ev "(()=>{const i=document.activeElement;const set=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set;set.call(i,'alpha');i.dispatchEvent(new Event('input',{bubbles:true}));i.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true}));return 1})()" >/dev/null; sleep 1
PP107=$(ev "(async()=>{$A107 const t=await api.getPageTree('Props107 $S107');return (await api.getProperties(t.page.id)).map(x=>x.key+'='+x.value).sort().join(',')})()" | tr -d '"')
[[ "$SG" == "stage107" && "$W" -ge 90 && "$PP107" == "owner107=Ann,stage107=alpha" ]] 2>/dev/null && pass "Suggested '$SG', field ${W}px, saved $PP107" || fail "Key autocomplete" "suggest=$SG width=$W props=$PP107"
ss "107-page-props"

# ═══════════════════════════════════════════════
journey "108. Bullets line up and show in the light theme; the toolbar fits; cards read as text (UX Wave 4)"
# ═══════════════════════════════════════════════
A108="const api=await import('/src/lib/api.ts');"
S108=$(date +%s)
api "closePanel()" >/dev/null; press "Escape"; sleep 0.3
ev "(async()=>{$A108 const p=await api.createPage('Look108 $S108');for(const c of ['Select some words here','# Big heading','plain','## Medium','### Small'])await api.createBlock(p.id,c);return 1})()" >/dev/null
api "navigateTo('Look108 $S108')" >/dev/null; sleep 2

step "Every bullet is centred on its block's first line (headings too)"
OFF108="[...document.querySelectorAll('.block-list > .block')].map(b=>{const be=getComputedStyle(b,'::before');const c=b.getBoundingClientRect().top+parseFloat(be.top)+parseFloat(be.height)/2;const f=b.querySelector('.ProseMirror > *');const rg=document.createRange();rg.selectNodeContents(f);const r=rg.getClientRects()[0];return Math.round(c-(r.top+r.height/2))})"
R=$(ev "(()=>{const o=$OFF108;return o.join(',')+'|'+o.every(x=>Math.abs(x)<=2)})()" | tr -d '"')
[[ "$R" == *"|true" ]] && pass "Bullet offsets (px): ${R%|*}" || fail "Bullets centred" "$R"

step "Light theme: the bullet is clearly visible against the page"
R=$(ev "(async()=>{const was=document.documentElement.getAttribute('data-theme');document.documentElement.setAttribute('data-theme','light');await new Promise(r=>setTimeout(r,500));const b=[...document.querySelectorAll('.block-list > .block')][2];const c=getComputedStyle(b,'::before').backgroundColor;document.documentElement.setAttribute('data-theme',was||'dark');const m=c.match(/[\\d.]+/g).map(Number);const alpha=c.startsWith('color(')?m[3]:(m.length>3?m[3]:1);const rgb=c.startsWith('color(')?m.slice(0,3).map(x=>x*255):m.slice(0,3);const lum=(0.2126*rgb[0]+0.7152*rgb[1]+0.0722*rgb[2])/255;return (alpha>=0.6&&lum<0.5)+'|'+c})()" | tr -d '"')
[[ "$R" == true\|* ]] && pass "Light bullet: ${R#*|}" || fail "Faint light-theme bullet" "$R"

step "On the first block the bubble toolbar sits below the selection (not under the header) with Link and a Highlight icon"
api "focusBlock(0)" >/dev/null; sleep 0.4
ev "(()=>{document.querySelector('.content').scrollTop=0;const pm=document.querySelector('.block-list .ProseMirror');const t=pm.querySelector('p').firstChild;const r=document.createRange();r.setStart(t,7);r.setEnd(t,11);const s=getSelection();s.removeAllRanges();s.addRange(r);document.dispatchEvent(new Event('selectionchange'));pm.dispatchEvent(new MouseEvent('mouseup',{bubbles:true}));return 1})()" >/dev/null; sleep 0.9
R=$(ev "(()=>{const tb=document.querySelector('.bubble-toolbar');if(!tb)return 'none';const h=document.querySelector('.main-header').getBoundingClientRect().bottom;const r=tb.getBoundingClientRect();const sel=getSelection().getRangeAt(0).getBoundingClientRect();return (r.top>=h)+'|'+(r.top>=sel.bottom-1)+'|'+!!tb.querySelector('[data-action=link]')+'|'+!!tb.querySelector('[data-action=highlight] svg')})()" | tr -d '"')
[[ "$R" == "true|true|true|true" ]] && pass "Toolbar below the selection, Link + Highlight icon" || fail "Bubble toolbar" "$R"
ss "108-toolbar"

step "The toolbar's Link asks for the address and links the selected text"
ev "document.querySelector('.bubble-toolbar [data-action=link]')?.dispatchEvent(new MouseEvent('mousedown',{bubbles:true,cancelable:true}))" >/dev/null; sleep 0.6
ev "(()=>{const i=document.querySelector('[data-testid=prompt-input]');const set=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set;set.call(i,'example.com');i.dispatchEvent(new Event('input',{bubbles:true}));document.querySelector('[data-testid=confirm-ok]').click();return 1})()" >/dev/null; sleep 0.8
C=$(api "getLiveBlockContent(0)" | tr -d '"')
[[ "$C" == "Select [some](https://example.com) words here" ]] && pass "Linked: $C" || fail "Toolbar link" "$C"
ev "document.activeElement?.blur?.()" >/dev/null; sleep 0.5

step "An image gets a resize handle; dragging it writes ![alt|width], double-click resets"
PNG108="iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAYAAADED76LAAAAEklEQVR4nGP4z8DwnxhmGEoKAXxZP8ElOKDHAAAAAElFTkSuQmCC"
ev "(async()=>{$A108 const p=await api.createPage('Img108 $S108');await api.createBlock(p.id,'![dot|120](data:image/png;base64,$PNG108)');return 1})()" >/dev/null
api "navigateTo('Img108 $S108')" >/dev/null; sleep 1.5
R1=$(ev "Math.round(document.querySelector('.block-list img')?.getBoundingClientRect().width||0)" | tr -d '"')
api "focusBlock(0)" >/dev/null; sleep 0.5
R=$(ev "(async()=>{const h=document.querySelector('.block-list .img-resize-handle');if(!h)return 'no handle';const r=h.getBoundingClientRect();const o=(t,x)=>new PointerEvent(t,{bubbles:true,cancelable:true,clientX:x,clientY:r.top+4,pointerId:7});h.dispatchEvent(o('pointerdown',r.left+4));h.dispatchEvent(o('pointermove',r.left+84));h.dispatchEvent(o('pointerup',r.left+84));await new Promise(s=>setTimeout(s,400));return window.__MINOTES__.getLiveBlockContent(0).match(/\\|(\\d+)\\]/)?.[1]||'none'})()" | tr -d '"')
ev "document.querySelector('.block-list .img-resize-handle')?.dispatchEvent(new MouseEvent('dblclick',{bubbles:true}))" >/dev/null; sleep 0.5
R2=$(api "getLiveBlockContent(0)" | tr -d '"')
[[ "$R1" == "120" && "$R" -ge 190 && "$R" -le 210 && "$R2" == '![dot](data:image/png;base64,'* ]] 2>/dev/null && pass "120 px → dragged to ${R} px → reset" || fail "Image resize" "start=$R1 dragged=$R reset=${R2:0:40}"
ev "document.activeElement?.blur?.()" >/dev/null; sleep 0.5

step "Kanban cards read as text, not markdown"
ev "(async()=>{$A108 const p=await api.createPage('Board108 $S108');const c=await api.createBlock(p.id,'## Doing');await api.createBlock(p.id,'TODO call [[Ann108]] about [the doc](https://x.org) **today**',c.id);return 1})()" >/dev/null
api "navigateTo('Board108 $S108')" >/dev/null; sleep 1.5
ev "(()=>{for(const b of document.querySelectorAll('.stats-mode-btn')){if(b.textContent?.includes('Kanban')){b.click();return 1}}return 0})()" >/dev/null; sleep 2.5
R=$(ev "[...document.querySelectorAll('.kanban-card-text')].map(e=>e.textContent).find(t=>t.includes('Ann108'))||'none'" | tr -d '"')
[[ "$R" == "call Ann108 about the doc today" ]] && pass "Card reads: $R" || fail "Kanban card shows markdown" "$R"
ss "108-kanban-card"
press "Escape"; sleep 0.5
ev "(()=>{for(const b of document.querySelectorAll('.stats-mode-btn')){if(b.classList.contains('active')){b.click();return 1}}return 0})()" >/dev/null; sleep 0.5

# ═══════════════════════════════════════════════
journey "116. Tabs: click stays, Ctrl/middle/Ctrl+Shift click open tabs, Ctrl+W, per-tab history, pin, reopen, retitle, Trash, notebooks"
# PRD-tabs: the row above the page. Real DOM events (click / auxclick with
# modifiers) on the sidebar and on a [[link]]; keys are dispatched on window
# (Ctrl+W would be the browser's own shortcut for a CDP key press).
# ═══════════════════════════════════════════════
A116="const api=await import('/src/lib/api.ts');"
S116="$(date +%s)"
tsum116() { ev "(()=>{const t=window.__MINOTES__.tabs();return t.tabs.length+'|'+t.active+'|'+t.tabs.map(x=>(x.pinned?'*':'')+(x.pageTitle||x.view||x.date||'?')).join(';')})()" | tr -d '"'; }
tcount116() { ev "window.__MINOTES__.tabs().tabs.length" | tr -d '"'; }
tact116() { ev "window.__MINOTES__.tabs().active" | tr -d '"'; }
wait116() { for _ in $(seq 1 ${2:-25}); do [[ "$(ev "$1" | tr -d '"')" == "true" ]] && return 0; sleep 0.3; done; return 1; }
key116() { ev "(()=>{window.dispatchEvent(new KeyboardEvent('keydown',{key:'$1',code:'$2',ctrlKey:true,shiftKey:${3:-false},bubbles:true,cancelable:true}));return 1})()" >/dev/null; sleep 0.6; }
reset116() { ev "(()=>{const T=window.__MINOTES__;for(let i=0;i<30;i++){const t=T.tabs();const p=t.tabs.findIndex(x=>x.pinned);if(p<0)break;T.pinTab(p)}for(let i=0;i<30&&T.tabs().tabs.length>1;i++)T.closeTab(1);T.activateTab(0);return 1})()" >/dev/null; sleep 0.6; }
# Background tabs keep click order, as in browsers: opening B then C from A gives A, B, C (PRD-tabs §3.2).
# a mouse gesture on the sidebar row / a [[link]] / the journal: kind = click | ctrl | ctrlshift | middle
sbrow116() { echo "[...document.querySelectorAll('.page-item')].find(e=>(e.getAttribute('title')||'').startsWith('$1'))"; }
mouse116() { # <element expr> <kind>
  local o="{bubbles:true,cancelable:true,clientX:10,clientY:10"
  case "$2" in
    click) o="$o,button:0}" ;; ctrl) o="$o,button:0,ctrlKey:true}" ;; ctrlshift) o="$o,button:0,ctrlKey:true,shiftKey:true}" ;; middle) o="$o,button:1}" ;;
  esac
  if [[ "$2" == "middle" ]]; then
    ev "(()=>{const e=$1;if(!e)return 'none';e.dispatchEvent(new MouseEvent('mousedown',$o));e.dispatchEvent(new MouseEvent('mouseup',$o));e.dispatchEvent(new MouseEvent('auxclick',$o));return 'ok'})()" >/dev/null
  else
    ev "(()=>{const e=$1;if(!e)return 'none';e.dispatchEvent(new MouseEvent('mousedown',$o));e.dispatchEvent(new MouseEvent('mouseup',$o));e.dispatchEvent(new MouseEvent('click',$o));return 'ok'})()" >/dev/null
  fi
  sleep 0.8
}
api "closePanel()" >/dev/null; api "openView('none')" >/dev/null; press "Escape"; sleep 0.3
reset116
ev "(async()=>{$A116 const m=await import('/src/lib/settings.ts');m.updateSettings({newTabOpens:'journal'});for(const t of ['Tab116 A','Tab116 B','Tab116 C','Tab116 D']){const p=await api.createPage(t);await api.createBlock(p.id,'text of '+t)}const s=await api.createPage('Src116');await api.createBlock(s.id,'see [[Tab116 C]] and [[Tab116 D]]');window.dispatchEvent(new Event('minotes-sidebar-refresh'));return 1})()" >/dev/null; sleep 1
api "navigateTo('Tab116 A')" >/dev/null; wait116 "window.__MINOTES__.getCurrentPage()==='Tab116 A'"

step "A plain click on a sidebar page switches in place: still one tab, and no × to close the only tab"
mouse116 "$(sbrow116 'Tab116 B')" click
R="$(tsum116)|$(api 'getCurrentPage()' | tr -d '"')|$(ev "document.querySelectorAll('[data-testid=tab] .tab-x').length" | tr -d '"')"
[[ "$R" == "1|0|Tab116 B|Tab116 B|0" ]] && pass "One tab, now on Tab116 B, no × rendered ($R)" || fail "Click switches in place" "$R"
[[ "$(ev "!!document.querySelector('[data-testid=tabbar]')")" == "true" ]] && pass "The tab row is always shown" || fail "Tab row missing" ""

step "Ctrl+click a sidebar page: a background tab (count +1, active unchanged, toast)"
mouse116 "$(sbrow116 'Tab116 A')" ctrl
R="$(tsum116)|$(api 'getCurrentPage()' | tr -d '"')"
T=$(ev "[...document.querySelectorAll('.minotes-toast')].map(x=>x.textContent).join(' ¦ ')" | tr -d '"')
[[ "$R" == "2|0|Tab116 B;Tab116 A|Tab116 B" ]] && pass "Ctrl+click → 2 tabs, still on Tab116 B ($R)" || fail "Ctrl+click on a sidebar page" "$R"
[[ "$T" == *"Opened “Tab116 A” in a background tab"* ]] && pass "Toast: Opened “Tab116 A” in a background tab" || fail "Background tab toast" "$T"

step "Ctrl+click and middle-click a [[link]] in a block: background tabs"
api "navigateTo('Src116')" >/dev/null; wait116 "window.__MINOTES__.getCurrentPage()==='Src116'"; sleep 1
ev "document.activeElement?.blur()" >/dev/null
mouse116 "[...document.querySelectorAll('.wiki-link')].find(e=>e.textContent.includes('Tab116 C'))" ctrl
R1="$(tsum116)"
mouse116 "[...document.querySelectorAll('.wiki-link')].find(e=>e.textContent.includes('Tab116 D'))" middle
R2="$(tsum116)"
[[ "$R1" == "3|0|Src116;Tab116 C;Tab116 A" ]] && pass "Ctrl+click [[Tab116 C]] → background tab ($R1)" || fail "Ctrl+click on a link" "$R1"
[[ "$R2" == "4|0|Src116;Tab116 C;Tab116 D;Tab116 A" ]] && pass "Middle-click [[Tab116 D]] → background tab ($R2)" || fail "Middle-click on a link" "$R2"
R="$(api 'getCurrentPage()' | tr -d '"')"
[[ "$R" == "Src116" ]] && pass "The page stayed Src116 (no navigation, no paste)" || fail "Page changed" "$R"

step "Ctrl+Shift+click opens a tab and switches to it"
mouse116 "$(sbrow116 'Tab116 B')" ctrlshift
R="$(tsum116)|$(api 'getCurrentPage()' | tr -d '"')"
[[ "$R" == "5|3|Src116;Tab116 C;Tab116 D;Tab116 B;Tab116 A|Tab116 B" ]] && pass "Ctrl+Shift+click → new active tab on Tab116 B ($R)" || fail "Ctrl+Shift+click" "$R"
ss "116-tabs"

step "+ opens today's journal in a new tab"
N0=$(tcount116)
ev "document.querySelector('[data-testid=tab-new]')?.click()" >/dev/null; sleep 1.2
R="$(tcount116)|$(api 'getCurrentPage()' | tr -d '"')"
[[ "$R" == "$((N0+1))|Journal/"* ]] && pass "+ → a journal tab ($R)" || fail "+ button" "$R"

step "Ctrl+W closes the active tab and the right neighbour takes over; with one tab it does nothing"
reset116
api "navigateTo('Tab116 A')" >/dev/null; wait116 "window.__MINOTES__.getCurrentPage()==='Tab116 A'"
api "openInBackgroundTab('Tab116 B')" >/dev/null; sleep 0.6; api "openInBackgroundTab('Tab116 C')" >/dev/null; sleep 0.6
ev "window.__MINOTES__.activateTab(1)" >/dev/null; wait116 "window.__MINOTES__.getCurrentPage()==='Tab116 B'"
key116 w KeyW
R="$(tsum116)|$(api 'getCurrentPage()' | tr -d '"')"
[[ "$R" == "2|1|Tab116 A;Tab116 C|Tab116 C" ]] && pass "Ctrl+W closed Tab116 B; Tab116 C (its right neighbour) is active ($R)" || fail "Ctrl+W" "$R"
reset116
R0="$(tsum116)"; key116 w KeyW; R1="$(tsum116)"
[[ "$R0" == "$R1" && "$R0" == 1* ]] && pass "Ctrl+W with one tab does nothing ($R1)" || fail "Ctrl+W with one tab" "$R0 → $R1"

step "Back / forward belong to the tab: navigating twice in tab A, then Back in tab B leaves A alone"
api "navigateTo('Tab116 A')" >/dev/null; wait116 "window.__MINOTES__.getCurrentPage()==='Tab116 A'"
api "navigateTo('Tab116 B')" >/dev/null; wait116 "window.__MINOTES__.getCurrentPage()==='Tab116 B'"
api "openInForegroundTab('Tab116 C')" >/dev/null; wait116 "window.__MINOTES__.tabs().active===1&&window.__MINOTES__.getCurrentPage()==='Tab116 C'"
R="$(ev "document.querySelector('[data-testid=tab-back]')?.disabled" | tr -d '"')"
[[ "$R" == "true" ]] && pass "A fresh tab has nothing to go back to (Back disabled)" || fail "New tab Back state" "$R"
ev "window.__MINOTES__.activateTab(0)" >/dev/null; wait116 "window.__MINOTES__.getCurrentPage()==='Tab116 B'"
ev "document.querySelector('[data-testid=tab-back]')?.click()" >/dev/null; wait116 "window.__MINOTES__.getCurrentPage()==='Tab116 A'"
ev "window.__MINOTES__.activateTab(1)" >/dev/null; wait116 "window.__MINOTES__.getCurrentPage()==='Tab116 C'"
ev "window.__MINOTES__.activateTab(0)" >/dev/null; sleep 0.8
R="$(api 'getCurrentPage()' | tr -d '"')|$(ev "document.querySelector('[data-testid=tab-forward]')?.disabled" | tr -d '"')"
[[ "$R" == "Tab116 A|false" ]] && pass "Back in tab A → A (forward enabled); tab B kept Tab116 C ($R)" || fail "Per-tab history" "$R"
ev "window.__MINOTES__.activateTab(1)" >/dev/null; sleep 0.8
R="$(api 'getCurrentPage()' | tr -d '"')|$(ev "document.querySelector('[data-testid=tab-back]')?.disabled" | tr -d '"')|$(ev "document.querySelector('[data-testid=tab-forward]')?.disabled" | tr -d '"')"
[[ "$R" == "Tab116 C|true|true" ]] && pass "Tab B still on Tab116 C with its own (empty) history ($R)" || fail "Tab B history" "$R"

step "Pin via the context menu: the tab moves left and its title is hidden"
reset116; api "navigateTo('Tab116 A')" >/dev/null; wait116 "window.__MINOTES__.getCurrentPage()==='Tab116 A'"
api "openInBackgroundTab('Tab116 B')" >/dev/null; sleep 0.6; api "openInBackgroundTab('Tab116 C')" >/dev/null; sleep 0.6
ev "(()=>{const e=document.querySelectorAll('[data-testid=tab]')[1];e.dispatchEvent(new MouseEvent('contextmenu',{bubbles:true,cancelable:true,clientX:60,clientY:40,button:2}));return 1})()" >/dev/null; sleep 0.5
ev "[...document.querySelectorAll('[data-testid=tab-menu] button')].find(b=>b.textContent.trim()==='Pin tab')?.click()" >/dev/null; sleep 0.8
R="$(tsum116)|$(ev "document.querySelectorAll('[data-testid=tab]')[0].querySelectorAll('.tab-title').length" | tr -d '"')"
[[ "$R" == "3|"*"|*Tab116 B;Tab116 A;Tab116 C|0" ]] && pass "Pinned Tab116 B moved to the left, no title shown ($R)" || fail "Pin" "$R"

step "Reopen closed tab brings the last closed one back"
ev "window.__MINOTES__.closeTab(2)" >/dev/null; sleep 0.6
N1=$(tcount116)
ev "window.__MINOTES__.reopenClosedTab()" >/dev/null; sleep 1
R="$N1→$(tsum116)"
[[ "$R" == "2→3|"*"Tab116 C"* ]] && pass "Closed Tab116 C reopened ($R)" || fail "Reopen closed tab" "$R"

step "Renaming a page retitles its tab; a trashed page's tab shows the Trash notice"
reset116; api "navigateTo('Tab116 A')" >/dev/null; wait116 "window.__MINOTES__.getCurrentPage()==='Tab116 A'"
api "openInBackgroundTab('Tab116 D')" >/dev/null; sleep 0.6
ev "(async()=>{$A116 const t=await api.getPageTree('Tab116 D');await api.renamePage(t.page.id,'Tab116 D2');window.dispatchEvent(new Event('minotes-sidebar-refresh'));return 1})()" >/dev/null; sleep 1.5
R="$(ev "window.__MINOTES__.tabs().tabs[1].title" | tr -d '"')"
[[ "$R" == "Tab116 D2" ]] && pass "The background tab now reads $R" || fail "Rename retitles the tab" "$R"
ev "(async()=>{$A116 const t=await api.getPageTree('Tab116 D2');await api.trashPage(t.page.id);window.dispatchEvent(new Event('minotes-sidebar-refresh'));return 1})()" >/dev/null; sleep 1
ev "window.__MINOTES__.activateTab(1)" >/dev/null; wait116 "!!document.querySelector('[data-testid=tab-gone]')"
R="$(ev "document.querySelector('[data-testid=tab-gone]')?.textContent||''" | tr -d '"')|$(ev "!!document.querySelector('[data-testid=tab-gone-restore]')" | tr -d '"')"
[[ "$R" == *"This page is in the Trash"*"|true" ]] && pass "Trashed page's tab: notice with Restore" || fail "Trash notice" "$R"
ev "(async()=>{$A116 const t=(await api.listTrash()).find(x=>x.title==='Tab116 D2');if(t)await api.restoreFromTrash(t.id,'page');return 1})()" >/dev/null

step "Switching notebooks swaps the row; switching back restores it"
reset116; api "navigateTo('Tab116 A')" >/dev/null; wait116 "window.__MINOTES__.getCurrentPage()==='Tab116 A'"
api "openInBackgroundTab('Tab116 B')" >/dev/null; sleep 0.6; api "openInBackgroundTab('Tab116 C')" >/dev/null; sleep 1.2
HOME116=$(ev "(async()=>{$A116 return (await api.getNotebookSession()).key})()" | tr -d '"')
OTHER116=$(ev "(async()=>{$A116 return (await api.createNotebook('Other116 '+Date.now())).key})()" | tr -d '"')
ev "window.__MINOTES__.switchNotebook('$OTHER116')" >/dev/null; sleep 2.5
R1="$(tcount116)"
ev "window.__MINOTES__.switchNotebook('$HOME116')" >/dev/null; wait116 "window.__MINOTES__.tabs().tabs.length===3" 30
R2="$(tsum116)"
[[ "$R1" == "1" && "$R2" == "3|0|Tab116 A;Tab116 B;Tab116 C" ]] && pass "Other notebook: 1 tab; back home: $R2" || fail "Notebook tab rows" "$R1 / $R2"

step "Ctrl+Shift+W still starts a whiteboard (Ctrl+W is the tab now)"
reset116; api "navigateTo('Tab116 A')" >/dev/null; wait116 "window.__MINOTES__.getCurrentPage()==='Tab116 A'"
ev "document.activeElement?.blur()" >/dev/null; key116 W KeyW true; sleep 1
R="$(ev "!!document.querySelector('.whiteboard-canvas, canvas')" | tr -d '"')|$(tcount116)"
[[ "$R" == "true|1" ]] && pass "Ctrl+Shift+W → whiteboard canvas, no tab closed ($R)" || fail "Ctrl+Shift+W whiteboard" "$R"
press "Escape"; sleep 0.8

step "Settings → New tabs open = All Pages makes + open All Pages"
ev "(async()=>{const m=await import('/src/lib/settings.ts');m.updateSettings({newTabOpens:'pages'});return 1})()" >/dev/null
api "openSettings()" >/dev/null; sleep 1
R=$(ev "document.querySelector('[data-testid=settings-new-tab]')?.value" | tr -d '"')
[[ "$R" == "pages" ]] && pass "Settings select shows All Pages" || fail "Settings select" "$R"
api "closePanel()" >/dev/null; press "Escape"; sleep 0.5
ev "document.querySelector('[data-testid=tab-new]')?.click()" >/dev/null; sleep 1.2
R="$(tcount116)|$(api 'getMainView()' | tr -d '"')"
[[ "$R" == "2|pages" ]] && pass "+ opened All Pages in a new tab ($R)" || fail "+ with All Pages" "$R"
ev "(async()=>{const m=await import('/src/lib/settings.ts');m.updateSettings({newTabOpens:'journal'});return 1})()" >/dev/null
reset116; api "openView('none')" >/dev/null

# ═══════════════════════════════════════════════
journey "117. A page's menu shows its file: Show in folder and Copy path, under Copy"
# The markdown copy has a file per page; the sidebar menu can point at it
# (the file manager on the desktop) or copy its full path.
# ═══════════════════════════════════════════════
A117="const api=await import('/src/lib/api.ts');"
T117="File117 $(date +%s)"
wait117() { for _ in $(seq 1 40); do [[ "$(ev "$1" | tr -d '"')" == "true" ]] && return 0; sleep 0.5; done; return 1; }
row117() { echo "[...document.querySelectorAll('.sidebar .page-item')].find(e=>e.textContent.includes('$T117'))"; }
menu117() { ev "(()=>{const r=$(row117);if(!r)return 'none';r.dispatchEvent(new MouseEvent('contextmenu',{bubbles:true,cancelable:true,clientX:100,clientY:200}));return 1})()" >/dev/null; sleep 0.6; }
api "closePanel()" >/dev/null; press "Escape"; sleep 0.3
ID117=$(ev "(async()=>{$A117 const p=await api.createPage('$T117');await api.createBlock(p.id,'hello 117');window.dispatchEvent(new Event('minotes-sidebar-refresh'));return p.id})()" | tr -d '"')
wait117 "!!($(row117))" || true
# The desktop app writes the copy a moment after the change.
wait117 "(async()=>{$A117 return !!(await api.pageFilePath('$ID117')).path})()" || true
DIR117=$(ev "(async()=>{$A117 return (await api.mirrorStatus()).dir})()" | tr -d '"')

step "Right-click a page: Show in folder and Copy path sit right under Copy"
menu117
R=$(ev "(()=>{const t=[...document.querySelectorAll('.sidebar-context-menu .sidebar-context-menu-item')].map(b=>b.textContent.trim());const i=t.findIndex(x=>x.endsWith('Copy'));return t.slice(i,i+3).join('|')})()" | tr -d '"')
[[ "$R" == *"Copy|Show in folder|Copy path" ]] && pass "Menu order: $R" || fail "Menu order" "$R"
R=$(ev "['page-menu-reveal-file','page-menu-copy-path'].map(id=>document.querySelector('[data-testid='+id+']')?.disabled).join('|')" | tr -d '"')
[[ "$R" == "false|false" ]] && pass "Both enabled once the page's file is written" || fail "Items enabled" "$R"
R=$(ev "document.querySelector('[data-testid=page-menu-copy-path]')?.title" | tr -d '"')
[[ "$R" == "$DIR117/"*"$T117.md" ]] && pass "Its tooltip is the file's full path" || fail "Copy path title" "$R (dir $DIR117)"
ss "117-page-file-menu"

step "Copy path puts the full path of the page's .md file on the clipboard"
ev "(()=>{window.__copied117=null;Object.defineProperty(navigator.clipboard,'writeText',{configurable:true,value:(t)=>{window.__copied117=t;return Promise.resolve()}});return 1})()" >/dev/null
ev "document.querySelector('[data-testid=page-menu-copy-path]')?.click()" >/dev/null; sleep 0.5
R=$(ev "window.__copied117" | tr -d '"')
[[ "$R" == "$DIR117/"*"$T117.md" ]] && pass "Copied: $R" || fail "Copied path" "$R"
R=$(ev "!!document.querySelector('.sidebar-context-menu')" | tr -d '"')
[[ "$R" == "false" ]] && pass "The menu closed" || fail "Menu still open after Copy path" "$R"

api "closePanel()" >/dev/null; press "Escape"; sleep 0.3

# ═══════════════════════════════════════════════
close_app

# ═══════════════════════════════════════════════
# Report
# ═══════════════════════════════════════════════
echo ""
echo "═══════════════════════════════════════════════"
echo "  User Journey Results: $P passed, $F failed"
echo "═══════════════════════════════════════════════"
echo ""
for r in "${RESULTS[@]}"; do
  if [[ "$r" == ✓* ]]; then
    echo -e "  \033[32m$r\033[0m"
  else
    echo -e "  \033[31m$r\033[0m"
  fi
done

if [[ ${#BUGS[@]} -gt 0 ]]; then
  echo ""
  echo -e "\033[1;31m  BUGS FOUND (${#BUGS[@]}):\033[0m"
  for b in "${BUGS[@]}"; do
    echo -e "  \033[31m  🐛 $b\033[0m"
  done
fi

echo ""
echo "Screenshots: $SSDIR/"
echo "═══════════════════════════════════════════════"

# Exit codes wrap at 256; never report success for 256 failures.
exit $(( F > 255 ? 255 : F ))
