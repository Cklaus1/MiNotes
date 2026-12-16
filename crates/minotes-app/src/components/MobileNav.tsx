import Icon from "./Icon";

export interface MobileNavProps {
  activeTab: string;
  drawerOpen?: boolean;
  onTodayClick: () => void;
  onTasksClick: () => void;
  onNewPageClick: () => void;
  onSearchClick: () => void;
  onMenuClick: () => void;
}

export const MOBILE_NAV_TAB_IDS = ["today", "tasks", "new", "search", "menu"] as const;

export default function MobileNav({
  activeTab,
  drawerOpen,
  onTodayClick,
  onTasksClick,
  onNewPageClick,
  onSearchClick,
  onMenuClick,
}: MobileNavProps) {
  const tabs = [
    { id: "today", label: "Today", icon: "journal" as const, onClick: onTodayClick },
    { id: "tasks", label: "Tasks", icon: "check" as const, onClick: onTasksClick },
    { id: "new", label: "New", icon: "plus" as const, onClick: onNewPageClick, primary: true },
    { id: "search", label: "Search", icon: "search" as const, onClick: onSearchClick },
    { id: "menu", label: "Menu", icon: "sidebar" as const, onClick: onMenuClick },
  ];

  return (
    <nav className="mobile-nav" aria-label="Mobile navigation">
      <div className="mobile-nav-tabs">
        {tabs.map((tab) => {
          const isActive = tab.id === "menu" ? !!drawerOpen : activeTab === tab.id;
          return (
            <button
              key={tab.id}
              type="button"
              className={`mobile-nav-tab${tab.primary ? " mobile-nav-tab-primary" : ""}${isActive ? " active" : ""}`}
              onClick={tab.onClick}
              aria-current={isActive ? "page" : undefined}
              data-mobile-tab={tab.id}
              aria-expanded={tab.id === "menu" ? !!drawerOpen : undefined}
            >
              <span className="mobile-nav-tab-icon"><Icon name={tab.icon} size={20} /></span>
              <span className="mobile-nav-tab-label">{tab.label}</span>
            </button>
          );
        })}
      </div>
    </nav>
  );
}
