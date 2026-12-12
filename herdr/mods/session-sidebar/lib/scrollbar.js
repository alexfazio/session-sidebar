// Pure geometry helpers for the Apple-native Rex-style overlay sidebar scrollbar.

import { SIDEBAR_GRID } from "./sidebar_grid.js";

export const OVERLAY_SCROLLBAR_FADE_MS = 650;
export const OVERLAY_SCROLLBAR_HOVER_LEAVE_MS = 320;
export const OVERLAY_SCROLLBAR_MIN_THUMB = 28;

// Symmetric outer horizontal margins matching Rex (10pt left === 10pt right); the overlay
// scrollbar stays strictly inside the 10pt right lane with zero overlap on pills or cards.
export const SIDEBAR_LIST_PAD_LEFT = SIDEBAR_GRID.outerX;
export const SIDEBAR_LIST_PAD_RIGHT = SIDEBAR_GRID.outerX;
export const OVERLAY_SCROLLBAR_RIGHT_INSET = SIDEBAR_GRID.scrollbarRightInset;
export const OVERLAY_SCROLLBAR_THUMB_INSET = SIDEBAR_GRID.scrollbarThumbInset;
export const OVERLAY_SCROLLBAR_REST_LANE_WIDTH = SIDEBAR_GRID.scrollbarRestLaneWidth;
export const OVERLAY_SCROLLBAR_HOVER_LANE_WIDTH = SIDEBAR_GRID.scrollbarHoverLaneWidth;
export const OVERLAY_SCROLLBAR_REST_THUMB_WIDTH = SIDEBAR_GRID.scrollbarRestThumbWidth;
export const OVERLAY_SCROLLBAR_HOVER_THUMB_WIDTH = SIDEBAR_GRID.scrollbarHoverThumbWidth;

export function computeOverlayScrollbar({
  offsetY,
  contentHeight,
  viewportHeight,
  trackHeight,
  minThumbHeight = OVERLAY_SCROLLBAR_MIN_THUMB,
}) {
  if (
    !Number.isFinite(contentHeight)
    || !Number.isFinite(viewportHeight)
    || !Number.isFinite(trackHeight)
    || viewportHeight <= 0
    || trackHeight <= 0
    || contentHeight <= viewportHeight + 1
  ) {
    return null;
  }

  const maxOffset = Math.max(0, contentHeight - viewportHeight);
  const clampedOffset = Math.max(0, Math.min(maxOffset, Number.isFinite(offsetY) ? offsetY : 0));
  const progress = maxOffset > 0 ? clampedOffset / maxOffset : 0;
  const proportional = (viewportHeight / contentHeight) * trackHeight;
  const thumbHeight = Math.max(Math.min(minThumbHeight, trackHeight), Math.min(trackHeight, Math.round(proportional)));
  const travel = Math.max(0, trackHeight - thumbHeight);
  const thumbTop = Math.round(progress * travel);

  return {
    thumbTop,
    thumbHeight,
    maxOffset,
    progress,
  };
}

export function scrollIndexForTrackPosition({ localY, trackHeight, thumbHeight, itemCount }) {
  if (!Number.isInteger(itemCount) || itemCount <= 0) return null;
  if (itemCount === 1) return 0;
  const travel = Math.max(1, (Number.isFinite(trackHeight) ? trackHeight : 0) - (Number.isFinite(thumbHeight) ? thumbHeight : 0));
  const halfThumb = (Number.isFinite(thumbHeight) ? thumbHeight : 0) / 2;
  const frac = Math.max(0, Math.min(1, ((Number.isFinite(localY) ? localY : 0) - halfThumb) / travel));
  return Math.max(0, Math.min(itemCount - 1, Math.round(frac * (itemCount - 1))));
}
