// GPUI view rendering helpers for the native browser pane toolbar, start screen, and frame stack.

import { div, image } from "gpui-kit";
import { Input, h_flex, v_flex } from "gpui-base";
import { displayHostForUrl } from "../lib/browser_cdp.js";
import { glassPalette, ownIcon } from "./icons.js";

function renderNavButton(t, g, id, iconName, label, enabled, onClick) {
  return h_flex()
    .id(id)
    .size(24)
    .flex_none()
    .items_center()
    .justify_center()
    .rounded(6)
    .text_color(enabled ? t.muted : t.dim)
    .opacity(enabled ? 0.9 : 0.35)
    .when(enabled, (el) => el.cursor_pointer().hover((s) => s.bg(g.hover).text_color(t.foreground)))
    .tooltip(label)
    .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
    .when(enabled, (el) => el.on_click((_e, cx) => { cx.stop_propagation(); onClick(cx); }))
    .child(ownIcon(iconName, 13.5));
}

function renderStartScreen(pane, t, g) {
  const shortcuts = [
    { label: "fly.io", url: "https://fly.io" },
    { label: "localhost:3000", url: "http://localhost:3000" },
    { label: "github.com", url: "https://github.com" },
  ];
  return v_flex()
    .size_full()
    .items_center()
    .justify_center()
    .gap(14)
    .bg(t.background)
    .child(
      h_flex()
        .size(44)
        .rounded_full()
        .items_center()
        .justify_center()
        .border_1()
        .border_color(g.circleBtnBorder)
        .bg(g.circleBtnBg)
        .text_color(t.muted)
        .child(ownIcon("globe", 20))
    )
    .child(
      div()
        .text_size(14)
        .font_medium()
        .text_color(t.foreground)
        .child(pane.machine ? `Browser · ${pane.machine}` : "Browser")
    )
    .child(
      div()
        .text_size(12)
        .text_color(t.dim)
        .child(
          pane.errorText
            ? pane.errorText
            : pane.machine
              ? `Network and localhost requests proxy through ${pane.machine}.`
              : "Enter a URL or search term above and press Enter."
        )
    )
    .child(
      h_flex()
        .gap(8)
        .items_center()
        .children(
          shortcuts.map((item) =>
            h_flex()
              .id(`bp-quick-${pane.paneTag}-${item.label}`)
              .h(28)
              .px(11)
              .items_center()
              .rounded_full()
              .border_1()
              .border_color(g.circleBtnBorder)
              .bg(g.circleBtnBg)
              .text_size(12)
              .text_color(t.muted)
              .cursor_pointer()
              .hover((s) => s.bg(g.circleBtnHoverBg).border_color(g.circleBtnHoverBorder).text_color(t.foreground))
              .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
              .on_click((_e, cx) => {
                cx.stop_propagation();
                pane.navigate(item.url, cx);
              })
              .child(item.label)
          )
        )
    );
}

export function renderBrowserPane(pane, t) {
  const g = glassPalette(t);
  const framePaths = pane.frameRing.paths();
  const hasFrames = framePaths.length > 0 && pane.currentUrl && pane.currentUrl !== "about:blank";

  const toolbar = h_flex()
    .id(`bp-bar-${pane.paneTag}`)
    .h(36)
    .w_full()
    .flex_none()
    .px(8)
    .gap(6)
    .items_center()
    .border_b_1()
    .border_color(t.border)
    .bg(t.background)
    .child(
      h_flex()
        .gap(2)
        .flex_none()
        .items_center()
        .child(renderNavButton(t, g, `bp-back-${pane.paneTag}`, "arrow-left", "Back (⌘[)", pane.canGoBack, (c2) => pane.goHistory(-1, c2)))
        .child(renderNavButton(t, g, `bp-fwd-${pane.paneTag}`, "arrow-right", "Forward (⌘])", pane.canGoForward, (c2) => pane.goHistory(1, c2)))
        .child(
          renderNavButton(
            t,
            g,
            `bp-reload-${pane.paneTag}`,
            pane.loading ? "xmark" : "reload",
            pane.loading ? "Stop loading" : "Reload (⌘R)",
            Boolean(pane.currentUrl),
            (c2) => pane.reload(false, c2)
          )
        )
    )
    .child(
      h_flex()
        .id(`bp-url-box-${pane.paneTag}`)
        .h(26)
        .flex_1()
        .min_w(0)
        .px(9)
        .gap(6)
        .items_center()
        .rounded_full()
        .border_1()
        .border_color(pane.urlFocused ? t.accent : g.inputBorder)
        .bg(pane.urlFocused ? g.inputFocusBg : g.inputBg)
        .on_key_down((e, c2) => {
          if (e.key === "enter" || e.key === "return") {
            c2.stop_propagation();
            pane.navigate(pane.urlInput.value(), c2);
          } else if (e.key === "escape") {
            c2.stop_propagation();
            pane.urlInput.set_value(pane.currentUrl);
            pane.urlInput.blur();
            pane.viewportFocus.focus();
            c2.notify();
          }
        })
        .child(
          pane.loading
            ? ownIcon("spinner", 12).flex_none().text_color(t.accent).spin(900)
            : ownIcon("globe", 12.5).flex_none().text_color(t.dim)
        )
        .child(Input.new(pane.urlInput).flex_1().h_full().min_w(0).text_size(12).text_color(t.foreground))
    )
    .when(Boolean(pane.machine), (el) =>
      el.child(
        h_flex()
          .flex_none()
          .h(22)
          .px(8)
          .gap(4)
          .items_center()
          .rounded_full()
          .border_1()
          .border_color(g.circleBtnBorder)
          .bg(g.circleBtnBg)
          .text_size(11)
          .text_color(t.muted)
          .tooltip(`Traffic and localhost proxied through ${pane.machine}`)
          .child(ownIcon("laptop", 11).text_color(t.dim))
          .child(pane.machine)
      )
    );

  const viewport = div()
    .id(`bp-view-${pane.paneTag}`)
    .relative()
    .flex_1()
    .w_full()
    .min_h(0)
    .overflow_hidden()
    .bg(t.background)
    .track_focus(pane.viewportFocus)
    .on_size_change(({ width, height }, c2) => pane.handleViewportResize(width, height, c2))
    .on_mouse_move((e, c2) => pane.dispatchMouseMove(e.local_position, e.modifiers, e.pressed_button, c2))
    .on_window_mouse_move((e, c2) => {
      if (pane.pressedButton && e.local_position) {
        pane.dispatchMouseMove(e.local_position, e.modifiers, pane.pressedButton, c2);
      }
    })
    .on_mouse_down("left", (e, c2) => pane.handleMouseDown("left", e, c2))
    .on_mouse_down("right", (e, c2) => pane.handleMouseDown("right", e, c2))
    .on_mouse_down("middle", (e, c2) => pane.handleMouseDown("middle", e, c2))
    .on_mouse_down("back", (e, c2) => pane.handleMouseDown("back", e, c2))
    .on_mouse_down("forward", (e, c2) => pane.handleMouseDown("forward", e, c2))
    .on_mouse_up("left", (e, c2) => pane.handleMouseUp("left", e, c2))
    .on_mouse_up("right", (e, c2) => pane.handleMouseUp("right", e, c2))
    .on_mouse_up("middle", (e, c2) => pane.handleMouseUp("middle", e, c2))
    .on_window_mouse_up("left", (e, c2) => {
      if (pane.pressedButton === "left") pane.handleMouseUp("left", e, c2);
    })
    .on_scroll_wheel((e) => pane.handleScrollWheel(e))
    .on_key_down((e, c2) => pane.handleViewportKeyDown(e, c2))
    .on_key_up((e, c2) => pane.handleViewportKeyUp(e, c2))
    .when(hasFrames, (el) =>
      el.children(
        framePaths.map((relPath) => image(relPath).absolute().inset_0().size_full())
      )
    )
    .when(!hasFrames, (el) =>
      el.child(
        pane.errorText
          ? renderStartScreen(pane, t, g)
          : pane.currentUrl && pane.currentUrl !== "about:blank"
            ? v_flex()
                .size_full()
                .items_center()
                .justify_center()
                .gap(10)
                .bg(t.background)
                .child(ownIcon("spinner", 18).text_color(t.accent).spin(900))
                .child(div().text_size(12.5).text_color(t.muted).child(pane.statusText || `Loading ${displayHostForUrl(pane.currentUrl)}…`))
            : renderStartScreen(pane, t, g)
      )
    );

  return v_flex()
    .id(`bp-root-${pane.paneTag}`)
    .size_full()
    .min_h(0)
    .bg(t.background)
    .child(toolbar)
    .child(viewport);
}
