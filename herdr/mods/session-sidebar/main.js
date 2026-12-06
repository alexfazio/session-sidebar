// Session Sidebar — native Herdr Desktop mod.
// Dispatches layout parts ("top" | "body" | "foot") and overlay views ("view" | "status" | "inbox" | "menu" | "confirm").

import { View, div } from "gpui-kit";
import { layout, props, theme, window } from "herdr";
import { SidebarBody } from "./ui/body.js";
import { renderFooter } from "./ui/footer.js";
import { SidebarOverlay } from "./ui/overlays.js";
import { DEFAULT_SIDEBAR_WIDTH, SIDEBAR, expanded, findNode, rememberWidth } from "./ui/sidebar_layout.js";
import { renderTopbar } from "./ui/topbar.js";

export default class SessionSidebar extends View {
  init(_props, cx) {
    const options = props() ?? {};
    if (options.overlayView) {
      this.overlay = new SidebarOverlay(options, cx);
      return;
    }
    this.part = options.part ?? "body";
    if (this.part === "body") {
      this.body = new SidebarBody(cx);
    }
  }

  async close() {
    this.body?.close();
  }

  render() {
    const t = theme();
    if (this.overlay) return this.overlay.render(t);

    const root = layout();
    const node = findNode(root, SIDEBAR.id);
    const width = node?.size?.px ?? DEFAULT_SIDEBAR_WIDTH;
    const narrow = !expanded(width);
    const mac = window()?.platform === "macos";

    if (this.part === "top") {
      rememberWidth(root, node);
      return renderTopbar(t, narrow, mac);
    }
    if (this.part === "foot") {
      return renderFooter(t, narrow);
    }
    return this.body ? this.body.render(t, narrow) : div().size_full();
  }
}
