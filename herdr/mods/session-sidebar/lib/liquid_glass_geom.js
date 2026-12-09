// Pure exact cubic-Bezier geometry for Apple Tahoe / Rex Liquid Glass directional capsule rims.
// Produces a 1pt perimeter split into NW & SE specular peaks and vanishing NE & SW 45° corners
// so both single-line pills and taller Activity cards share the exact same Liquid Glass lighting.

const K90 = 0.5522847498; // (4/3) * tan(pi/8) for an exact 90° circular arc
const K45 = 0.2652164898; // (4/3) * tan(pi/16) for an exact 45° circular arc
const SQRT1_2 = Math.SQRT1_2;

function arcBezier(cx, cy, r, a0, a1, kappa) {
  const c0 = Math.cos(a0);
  const s0 = Math.sin(a0);
  const c1 = Math.cos(a1);
  const s1 = Math.sin(a1);
  const dir = a1 >= a0 ? 1 : -1;
  const x0 = cx + r * c0;
  const y0 = cy + r * s0;
  const x1 = cx + r * c1;
  const y1 = cy + r * s1;
  return {
    x0,
    y0,
    cx1: x0 - dir * kappa * r * s0,
    cy1: y0 + dir * kappa * r * c0,
    cx2: x1 + dir * kappa * r * s1,
    cy2: y1 - dir * kappa * r * c1,
    x1,
    y1,
  };
}

export function buildLiquidGlassSpec({ width, height, radius, strokeInset = 0.5 }) {
  if (
    !Number.isFinite(width)
    || !Number.isFinite(height)
    || width < 8
    || height < 8
  ) {
    return null;
  }

  const w = Math.round(width);
  const h = Math.round(height);
  const clampedR = Math.max(2, Math.min(Number.isFinite(radius) ? radius : h / 2, w / 2, h / 2));
  const x0 = strokeInset;
  const y0 = strokeInset;
  const x1 = w - strokeInset;
  const y1 = h - strokeInset;
  const rr = Math.max(1, clampedR - strokeInset);

  const tlX = x0 + rr;
  const tlY = y0 + rr;
  const trX = x1 - rr;
  const trY = y0 + rr;
  const brX = x1 - rr;
  const brY = y1 - rr;
  const blX = x0 + rr;
  const blY = y1 - rr;

  const hasVerticalSides = brY - trY > 0.5;
  const hasHorizontalEdges = trX - tlX > 0.5;

  // Screen coordinates: 0 = East, +pi/2 = South, pi = West, -pi/2 (3pi/2) = North.
  const nw = arcBezier(tlX, tlY, rr, Math.PI, 1.5 * Math.PI, K90);
  const neOut = arcBezier(trX, trY, rr, -0.5 * Math.PI, -0.25 * Math.PI, K45);
  const neIn = arcBezier(trX, trY, rr, -0.25 * Math.PI, 0, K45);
  const se = arcBezier(brX, brY, rr, 0, 0.5 * Math.PI, K90);
  const swOut = arcBezier(blX, blY, rr, 0.5 * Math.PI, 0.75 * Math.PI, K45);
  const swIn = arcBezier(blX, blY, rr, 0.75 * Math.PI, Math.PI, K45);

  return {
    width: w,
    height: h,
    radius: clampedR,
    innerRadius: rr,
    hasVerticalSides,
    hasHorizontalEdges,
    neMid: { x: trX + rr * SQRT1_2, y: trY - rr * SQRT1_2 },
    swMid: { x: blX - rr * SQRT1_2, y: blY + rr * SQRT1_2 },
    nwArc: [nw],
    seArc: [se],
    topEdge: { x0: tlX, y0, x1: trX, y1: y0 },
    bottomEdge: { x0: blX, y0: y1, x1: brX, y1 },
    leftEdge: { x0, y0: tlY, x1: x0, y1: blY },
    rightEdge: { x0: x1, y0: trY, x1, y1: brY },
    neFadeOut: { curve: neOut, fromAlpha: 1, toAlpha: 0 },
    neFadeIn: { curve: neIn, fromAlpha: 0, toAlpha: 1 },
    swFadeOut: { curve: swOut, fromAlpha: 1, toAlpha: 0 },
    swFadeIn: { curve: swIn, fromAlpha: 0, toAlpha: 1 },
  };
}
