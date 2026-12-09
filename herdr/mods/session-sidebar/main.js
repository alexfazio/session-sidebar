// Session Sidebar — native Herdr Desktop mod.
// Dispatches layout parts ("top" | "body" | "tabs" | "pane" | "browser") and overlay views ("view" | "status" | "inbox" | "menu" | "confirm").

import { View, div } from "gpui-kit";
import { layout, props, theme, window } from "herdr";
import { SidebarBody } from "./ui/body.js";
import { BrowserPane } from "./ui/browser_pane.js";
import { SidebarOverlay } from "./ui/overlays.js";
import { renderPaneHeader } from "./ui/pane_header.js";
import { SidebarPicker } from "./ui/picker.js";
import { DEFAULT_SIDEBAR_WIDTH, SIDEBAR, expanded, findNode, rememberWidth } from "./ui/sidebar_layout.js";
import { SheetTabs } from "./ui/tabs.js";
import { renderTopbar } from "./ui/topbar.js";

export default class SessionSidebar extends View {
  init(_props, cx) {
    const options = props() ?? {};
    if (options.overlayView === "picker") {
      this.picker = new SidebarPicker(cx);
      return;
    }
    if (options.overlayView) {
      this.overlay = new SidebarOverlay(options, cx);
      return;
    }
    this.part = options.part ?? "body";
    if (this.part === "body") {
      this.body = new SidebarBody(cx);
    } else if (this.part === "tabs") {
      this.tabs = new SheetTabs();
    } else if (this.part === "browser") {
      this.browser = new BrowserPane(options, cx);
    }
  }

  async close() {
    this.body?.close();
    await this.browser?.close();
  }

  render(cx) {
    const t = theme();
    if (this.picker) return this.picker.render(t);
    if (this.overlay) return this.overlay.render(t);
    if (this.part === "tabs") {
      return this.tabs ? this.tabs.render(t, cx) : div().size_full();
    }
    if (this.part === "pane") {
      return renderPaneHeader(t);
    }
    if (this.part === "browser") {
      return this.browser ? this.browser.render(t, cx) : div().size_full();
    }

    const root = layout();
    const node = findNode(root, SIDEBAR.id);
    const width = node?.size?.px ?? DEFAULT_SIDEBAR_WIDTH;
    const narrow = !expanded(width);
    const mac = window()?.platform === "macos";

    if (this.part === "top") {
      rememberWidth(root, node);
      return renderTopbar(t, narrow, mac);
    }
    return this.body ? this.body.render(t, narrow, width, cx) : div().size_full();
  }
}
