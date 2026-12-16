import { describe, it, expect, vi } from "vitest";
import MobileNav, { MOBILE_NAV_TAB_IDS } from "./MobileNav";

describe("MobileNav (Mobile-First 5-button thumb dock)", () => {
  it("defines the 5 thumb-first tabs in calm order", () => {
    expect(MOBILE_NAV_TAB_IDS).toEqual(["today", "tasks", "new", "search", "menu"]);
  });

  it("renders all 5 tabs with active/expanded state and invokes callbacks", () => {
    const onTodayClick = vi.fn();
    const onTasksClick = vi.fn();
    const onNewPageClick = vi.fn();
    const onSearchClick = vi.fn();
    const onMenuClick = vi.fn();

    const tree = MobileNav({
      activeTab: "today",
      drawerOpen: true,
      onTodayClick,
      onTasksClick,
      onNewPageClick,
      onSearchClick,
      onMenuClick,
    });

    const tabsWrap = tree.props.children;
    const buttons = tabsWrap.props.children;
    expect(buttons).toHaveLength(5);

    const byId = Object.fromEntries(
      buttons.map((b: { props: Record<string, unknown> }) => [b.props["data-mobile-tab"], b.props]),
    );
    expect(byId.today["aria-current"]).toBe("page");
    expect(byId.new.className).toContain("mobile-nav-tab-primary");
    expect(byId.menu["aria-expanded"]).toBe(true);
    expect(byId.menu.className).toContain("active");

    (byId.today.onClick as () => void)();
    (byId.tasks.onClick as () => void)();
    (byId.new.onClick as () => void)();
    (byId.search.onClick as () => void)();
    (byId.menu.onClick as () => void)();

    expect(onTodayClick).toHaveBeenCalledTimes(1);
    expect(onTasksClick).toHaveBeenCalledTimes(1);
    expect(onNewPageClick).toHaveBeenCalledTimes(1);
    expect(onSearchClick).toHaveBeenCalledTimes(1);
    expect(onMenuClick).toHaveBeenCalledTimes(1);
  });
});
