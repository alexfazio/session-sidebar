// Apple-native Rex-style ⌘P Quick Switcher ("Go to…") overlay:
// Preserves 100% of Herdr's picker functionality (blocked/busy spaces first,
// collapsible quiet spaces, live filter, ↑/↓/Enter/Ctrl+D/Esc, sub-agent counts,
// new tab & new space on local/remote machines) with Rex's compact Liquid Glass aesthetic.

import { div } from "gpui-kit";
import { h_flex, v_flex, Input, InputState } from "gpui-base";
import {
  checking,
  closeOverlay,
  keys,
  props,
  run,
  settings,
  terminals,
  window,
} from "herdr";
import { buildPickerRows, initialPickerIndex } from "../lib/picker_model.js";
import { buildViewModel } from "../lib/view_model.js";
import {
  closeTabNow,
  collectSnapshot,
  fetchCoreMachines,
  readState,
  selectTab,
} from "./actions.js";
import {
  formatShortcut,
  glassPalette,
  markFill,
  ownIcon,
  spaceMark,
  statusColor,
} from "./icons.js";

function closeSelf() {
  const id = props()?.overlay;
  if (id) closeOverlay(id);
}

const ROW_HEIGHT = {
  head: 26,
  tab: 28,
  earlier: 34,
  new: 36,
  space: 28,
};

const MAX_LIST_HEIGHT = 368;

export class SidebarPicker {
  constructor(cx) {
    this.filter = "";
    this.at = null;
    this.scroll = 0;
    this.didInitialScroll = false;
    this.measuredHeight = null;
    this.showEarlier = false;
    this.coreMachines = [];
    this.handle = cx.focus_handle();

    this.input = InputState.new({ placeholder: "Go to a tab, space or agent…" });
    this.input.on("change", (_e, c) => {
      this.filter = this.input.value();
      const pickable = this.computeRows().filter((r) => r.kind !== "head");
      this.at = initialPickerIndex(pickable, this.filter);
      c.notify();
    });
    this.input.on("submit", (_e, c) => {
      const pickable = this.computeRows().filter((r) => r.kind !== "head");
      this.activate(pickable[this.at ?? 0], c);
    });
    this.input.focus();

    if (checking()) return;
    cx.timer.after(120, () => this.input.focus());
    cx.spawn(async (c) => {
      try {
        const list = await fetchCoreMachines();
        if (list) {
          this.coreMachines = list;
          c.notify();
        }
      } catch {}
    });
  }

  computeRows() {
    const snap = collectSnapshot({ coreMachines: this.coreMachines });
    const state = readState();
    const flatTabs = !state.activity && state.groupBy === "none"
      ? (() => {
          const vm = buildViewModel(snap, state, "");
          return [...vm.pinnedTabs, ...vm.flatTabs];
        })()
      : null;
    const connectedMachines = this.coreMachines
      .filter((m) => m.state === "connected" && !m.temporary)
      .map((m) => m.name);
    return buildPickerRows(snap, terminals(), {
      query: this.filter,
      showEarlier: this.showEarlier,
      connectedMachines,
      flatTabs,
    });
  }

  activate(row, cx) {
    if (!row) return;
    if (row.kind === "earlier") {
      const pickable = this.computeRows().filter((r) => r.kind !== "head");
      this.at = Math.max(0, pickable.findIndex((r) => r.kind === "earlier"));
      this.showEarlier = !this.showEarlier;
      this.input.focus();
      cx.notify();
      return;
    }
    closeSelf();
    if (row.kind === "tab") selectTab(row.tab);
    else if (row.kind === "new") run("tab.new");
    else if (row.kind === "space") run("space.new", { machine: row.machine ?? "" });
  }

  statusGlyph(t, g, status, selected) {
    if (status === "working") {
      return ownIcon("spinner", 11.5)
        .text_color(selected ? g.menuAccentText : statusColor(t, "working"))
        .spin(900);
    }
    if (status === "blocked" || status === "failed" || status === "done") {
      return div()
        .size(6.5)
        .rounded_full()
        .flex_none()
        .bg(selected ? g.menuAccentText : statusColor(t, status));
    }
    return div()
      .size(5.5)
      .rounded_full()
      .flex_none()
      .bg(selected ? "#ffffff80" : g.dark ? "#ffffff30" : "#00000022");
  }

  render(t) {
    const g = glassPalette(t);
    const mac = window()?.platform === "macos";
    const shortcutHint = (actionName) => formatShortcut(
      keys().find((k) => k.action === actionName)?.keys,
      mac
    );

    const rows = this.computeRows();
    const pickable = rows.filter((r) => r.kind !== "head");
    if (this.at === null) {
      this.at = initialPickerIndex(pickable, this.filter);
    }
    if (pickable.length > 0) {
      this.at = Math.max(0, Math.min(this.at, pickable.length - 1));
    } else {
      this.at = 0;
    }
    const sel = pickable[this.at] ?? null;

    const tops = [];
    let total = 0;
    for (const r of rows) {
      tops.push(total);
      total += ROW_HEIGHT[r.kind] ?? ROW_HEIGHT.tab;
    }
    const desiredHeight = Math.min(MAX_LIST_HEIGHT, Math.max(ROW_HEIGHT.tab, total));
    const viewHeight = this.measuredHeight && this.measuredHeight < desiredHeight
      ? Math.max(120, this.measuredHeight)
      : desiredHeight;
    const scrollable = total > viewHeight;
    const maxScroll = Math.max(0, total - viewHeight);
    this.scroll = Math.max(0, Math.min(this.scroll, maxScroll));

    const selIdx = sel ? rows.indexOf(sel) : -1;
    if (selIdx >= 0) {
      const top = tops[selIdx];
      const h = ROW_HEIGHT[sel.kind] ?? ROW_HEIGHT.tab;
      if (!this.didInitialScroll) {
        this.didInitialScroll = true;
        if (top + h > viewHeight) {
          this.scroll = Math.max(0, Math.min(maxScroll, top - Math.floor(viewHeight * 0.45)));
        }
      } else {
        if (top < this.scroll) this.scroll = top;
        if (top + h > this.scroll + viewHeight) this.scroll = top + h - viewHeight;
      }
    }

    const place = (el, i) => {
      if (!scrollable) return el;
      const h = ROW_HEIGHT[rows[i].kind] ?? ROW_HEIGHT.tab;
      return el
        .absolute()
        .left(0)
        .right(0)
        .top(tops[i] - this.scroll)
        .bottom(viewHeight - (tops[i] + h - this.scroll));
    };
    const visible = (i) => !scrollable || (tops[i] + (ROW_HEIGHT[rows[i].kind] ?? ROW_HEIGHT.tab) > this.scroll && tops[i] < this.scroll + viewHeight);

    const renderRow = (r) => {
      if (r.kind === "head") {
        const fill = markFill(t, r.space.color);
        const mark = spaceMark(t, r.space, fill);
        return h_flex()
          .h(ROW_HEIGHT.head)
          .px(13)
          .pt(7)
          .pb(2)
          .gap(6)
          .flex_none()
          .items_center()
          .text_size(11.5)
          .font_medium()
          .text_color(g.menuSectionText)
          .when(Boolean(mark), (el) => el.child(mark))
          .child(div().flex_initial().min_w(0).truncate().child(r.space.name))
          .when(Boolean(r.space.machine), (el) =>
            el.child(div().flex_none().text_size(11).opacity(0.75).child(`· ${r.space.hostName}`))
          );
      }

      const pickIdx = pickable.indexOf(r);
      const selected = r === sel;
      const onHover = (over, cx) => {
        if (over && this.at !== pickIdx) {
          this.at = pickIdx;
          cx.notify();
        }
      };

      if (r.kind === "earlier") {
        return v_flex()
          .h(ROW_HEIGHT.earlier)
          .flex_none()
          .justify_end()
          .child(div().mx(12).mb(3).h(1).flex_none().bg(g.menuDivider))
          .child(
            h_flex()
              .id("ss-pk-earlier")
              .mx(7)
              .h(26)
              .px(9)
              .gap(6)
              .rounded(8)
              .items_center()
              .text_size(12.5)
              .text_color(selected ? g.menuAccentText : g.menuSectionText)
              .when(selected, (el) => el.bg(g.pickerAccent))
              .cursor_pointer()
              .on_hover(onHover)
              .on_click((_e, cx) => this.activate(r, cx))
              .child(div().flex_1().min_w(0).truncate().child(`Earlier · ${r.count} quiet space${r.count === 1 ? "" : "s"}`))
              .child(ownIcon(this.showEarlier ? "chevron-down" : "chevron-right", 12).text_color(selected ? g.menuAccentText : g.menuHint))
          );
      }

      if (r.kind === "new" || r.kind === "space") {
        const isNewTab = r.kind === "new";
        const label = isNewTab ? "New Tab" : r.machine ? `New Space on ${r.machine}` : "New Space";
        const icon = isNewTab
          ? ownIcon("plus", 13)
          : r.machine
            ? ownIcon("globe", 13)
            : ownIcon("space-new", 14);
        const hint = isNewTab
          ? shortcutHint("tab.new")
          : !r.machine
            ? shortcutHint("space.new")
            : "";

        const actionRow = h_flex()
          .id(isNewTab ? "ss-pk-new-tab" : `ss-pk-new-space-${r.machine ?? "local"}`)
          .mx(7)
          .h(27)
          .px(9)
          .gap(8)
          .rounded(8)
          .flex_none()
          .items_center()
          .text_size(13)
          .text_color(selected ? g.menuAccentText : g.menuText)
          .when(selected, (el) => el.bg(g.pickerAccent))
          .cursor_pointer()
          .on_hover(onHover)
          .on_click((_e, cx) => this.activate(r, cx))
          .child(
            h_flex()
              .w(15)
              .flex_none()
              .items_center()
              .justify_center()
              .child(icon.text_color(selected ? g.menuAccentText : g.menuIcon))
          )
          .child(div().flex_1().min_w(0).truncate().child(label))
          .when(Boolean(hint), (el) =>
            el.child(div().flex_none().text_size(11.5).text_color(selected ? g.menuAccentHint : g.menuHint).child(hint))
          );

        if (isNewTab) {
          return v_flex()
            .h(ROW_HEIGHT.new)
            .flex_none()
            .justify_end()
            .child(div().mx(12).mb(4).h(1).flex_none().bg(g.menuDivider))
            .child(actionRow);
        }
        return h_flex().h(ROW_HEIGHT.space).flex_none().items_center().child(actionRow.flex_1());
      }

      const statusLabel = r.tab.status === "blocked"
        ? "needs you"
        : r.tab.status === "failed"
          ? "failed"
          : r.tab.status === "done"
            ? "done"
            : "";
      const meta = r.who + (r.team ? ` +${r.team}` : "");
      return h_flex()
        .id(`ss-pk-${r.tab.id}`)
        .mx(7)
        .h(ROW_HEIGHT.tab)
        .px(9)
        .gap(8)
        .rounded(8)
        .flex_none()
        .items_center()
        .text_size(13)
        .text_color(selected ? g.menuAccentText : g.menuText)
        .when(selected, (el) => el.bg(g.pickerAccent))
        .cursor_pointer()
        .on_hover(onHover)
        .on_click((_e, cx) => this.activate(r, cx))
        .child(
          h_flex()
            .w(14)
            .flex_none()
            .items_center()
            .justify_center()
            .child(this.statusGlyph(t, g, r.tab.status, selected))
        )
        .child(
          div()
            .flex_1()
            .min_w(0)
            .truncate()
            .when(selected || r.tab.active, (el) => el.font_medium())
            .child(r.tab.title)
        )
        .when(Boolean(statusLabel), (el) =>
          el.child(
            div()
              .flex_none()
              .text_size(11)
              .text_color(selected ? g.menuAccentHint : statusColor(t, r.tab.status))
              .child(statusLabel)
          )
        )
        .when(Boolean(meta), (el) =>
          el.child(
            div()
              .flex_none()
              .text_size(11)
              .text_color(selected ? g.menuAccentHint : g.menuHint)
              .child(meta)
          )
        )
        .when(r.tab.active, (el) =>
          el.child(ownIcon("check", 12.5).text_color(selected ? g.menuAccentText : g.menuHint))
        );
    };

    return v_flex()
      .id("ss-picker")
      .track_focus(this.handle)
      .w_full()
      .min_h(0)
      .bg(g.menuBg)
      .text_size(13)
      .on_key_down((e, cx) => {
        if (e.key === "escape") {
          closeSelf();
          cx.stop_propagation();
          return;
        }
        if (!pickable.length) return;
        if (e.key === "down") {
          this.at = (this.at + 1) % pickable.length;
        } else if (e.key === "up") {
          this.at = (this.at - 1 + pickable.length) % pickable.length;
        } else if (e.key === "enter") {
          this.activate(sel, cx);
          cx.stop_propagation();
          return;
        } else if (e.key === "d" && e.modifiers?.control) {
          if (sel?.kind === "tab") {
            closeSelf();
            closeTabNow(sel.tab);
          }
          cx.stop_propagation();
          return;
        } else {
          return;
        }
        cx.stop_propagation();
        cx.notify();
      })
      .child(
        div()
          .px(7)
          .pt(7)
          .pb(4)
          .flex_none()
          .child(
            h_flex()
              .h(32)
              .px(9)
              .gap(7)
              .rounded(9)
              .bg(g.menuInputBg)
              .items_center()
              .child(ownIcon("search", 13.5).flex_none().text_color(g.menuIcon))
              .child(
                Input.new(this.input)
                  .flex_1()
                  .h_full()
                  .min_w(0)
                  .text_size(13)
                  .text_color(g.menuText)
              )
              .when(Boolean(this.filter), (el) =>
                el.child(
                  h_flex()
                    .id("ss-pk-clear")
                    .size(16)
                    .flex_none()
                    .rounded_full()
                    .items_center()
                    .justify_center()
                    .text_color(g.menuHint)
                    .hover((s) => s.bg(g.hover).text_color(g.menuText))
                    .cursor_pointer()
                    .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
                    .on_click((_e, cx) => {
                      this.input.set_value("");
                      this.filter = "";
                      const nextPickable = this.computeRows().filter((r) => r.kind !== "head");
                      this.at = initialPickerIndex(nextPickable, "");
                      this.input.focus();
                      cx.notify();
                    })
                    .child(ownIcon("xmark", 10.5))
                )
              )
          )
      )
      .child(
        v_flex()
          .id("ss-pk-list")
          .relative()
          .w_full()
          .h(desiredHeight)
          .min_h(0)
          .mb(7)
          .when(this.scroll > 0, (el) => el.border_t(1).border_color(g.menuDivider))
          .overflow_hidden()
          .on_size_change((size, cx) => {
            const zoom = settings()?.zoom || 1;
            const nextH = Math.round(size.height / zoom);
            if (nextH > 0 && Math.abs(nextH - (this.measuredHeight ?? desiredHeight)) > 2) {
              this.measuredHeight = nextH;
              cx.notify();
            }
          })
          .when(scrollable, (el) =>
            el.on_scroll_wheel((e, cx) => {
              const delta = e.delta_lines?.y ? e.delta_lines.y * ROW_HEIGHT.tab : (e.delta?.y ?? 0);
              this.scroll = Math.max(0, Math.min(this.scroll - delta, maxScroll));
              while (this.at < pickable.length - 1 && tops[rows.indexOf(pickable[this.at])] < this.scroll) this.at++;
              while (this.at > 0 && tops[rows.indexOf(pickable[this.at])] + (ROW_HEIGHT[pickable[this.at].kind] ?? ROW_HEIGHT.tab) > this.scroll + viewHeight) this.at--;
              cx.notify();
            })
          )
          .children(rows.map((r, i) => (visible(i) ? place(renderRow(r), i) : null)).filter(Boolean))
      );
  }
}
