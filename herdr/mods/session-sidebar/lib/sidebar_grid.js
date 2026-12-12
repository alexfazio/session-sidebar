// Single source of truth for Rex-matched symmetric sidebar horizontal geometry.
// Measured from live 2x Retina Rex captures:
//   - Outer horizontal margin: 10.0 pt left === 10.0 pt right (0.0 pt asymmetry)
//   - Inner content axis: 20.0 pt from window/pane edge on both left and right
//     (icons, header titles, and trailing status/age/close/chevron controls)
//   - Overlay scrollbar lives strictly inside the 10 pt right margin without
//     overlapping pills, cards, or row content in rest or expanded hover states.

export const SIDEBAR_GRID = Object.freeze({
  outerX: 10,
  contentX: 20,
  tabRowBorder: 1,
  tabRowPadX: 9,   // outerX (10) + tabRowBorder (1) + tabRowPadX (9) === contentX (20)
  cardRowPadX: 10, // outerX (10) + cardRowPadX (10) === contentX (20)
  headerPadX: 10,  // outerX (10) + headerPadX (10) === contentX (20)
  topbarLightsLeft: 78,
  scrollbarRightInset: 1,
  scrollbarThumbInset: 1,
  scrollbarRestLaneWidth: 8,
  scrollbarHoverLaneWidth: 9,
  scrollbarRestThumbWidth: 5,
  scrollbarHoverThumbWidth: 7,
});

export function sidebarContentWidth(sidebarWidth = 264) {
  return Math.max(80, Math.round((sidebarWidth ?? 264) - SIDEBAR_GRID.outerX * 2));
}
