// Rex / macOS Tahoe Liquid Glass active tab capsule renderer.
// Combines a dark translucent glass body, soft lifted shadow, and directional 1pt specular rim
// (NW & SE bright glass meniscus, NE & SW vanishing 45° corners) for both Normal and Activity rows.

import { Background, PathBuilder, div } from "gpui-kit";
import { buildLiquidGlassSpec } from "../lib/liquid_glass_geom.js";

const RIM_PATH_CACHE = new Map();

function buildBezierStroke(curve, width = 1) {
  return PathBuilder.stroke(width)
    .move_to(curve.x0, curve.y0)
    .cubic_bezier_to(curve.x1, curve.y1, curve.cx1, curve.cy1, curve.cx2, curve.cy2)
    .build();
}

function buildLineStroke(edge, width = 1) {
  return PathBuilder.stroke(width)
    .move_to(edge.x0, edge.y0)
    .line_to(edge.x1, edge.y1)
    .build();
}

function cachedRimPaths(width, height, radius) {
  const w = Math.round(width);
  const h = Math.round(height);
  const r = Math.round(radius);
  const key = `${w}x${h}r${r}`;
  let cached = RIM_PATH_CACHE.get(key);
  if (cached) return cached;

  const spec = buildLiquidGlassSpec({ width: w, height: h, radius: r });
  if (!spec) return null;

  cached = {
    w: spec.width,
    h: spec.height,
    nw: buildBezierStroke(spec.nwArc[0], 1),
    se: buildBezierStroke(spec.seArc[0], 1),
    neOut: buildBezierStroke(spec.neFadeOut.curve, 1),
    neIn: buildBezierStroke(spec.neFadeIn.curve, 1),
    swOut: buildBezierStroke(spec.swFadeOut.curve, 1),
    swIn: buildBezierStroke(spec.swFadeIn.curve, 1),
    top: spec.hasHorizontalEdges ? buildLineStroke(spec.topEdge, 1) : null,
    bottom: spec.hasHorizontalEdges ? buildLineStroke(spec.bottomEdge, 1) : null,
    left: spec.hasVerticalSides ? buildLineStroke(spec.leftEdge, 1) : null,
    right: spec.hasVerticalSides ? buildLineStroke(spec.rightEdge, 1) : null,
  };

  // Bound cache size across dynamic window resizes.
  if (RIM_PATH_CACHE.size > 96) {
    const firstKey = RIM_PATH_CACHE.keys().next().value;
    if (firstKey) RIM_PATH_CACHE.delete(firstKey);
  }
  RIM_PATH_CACHE.set(key, cached);
  return cached;
}

function paintOverlay(path, background, w, h) {
  return window.paint_path(path, background).absolute().top(0).left(0).w(w).h(h);
}

export function renderLiquidGlassBackdrop(g, { width, height, radius, isCard = false, hasCallout = false, inSpaceCard = false }) {
  const shape = (el) => (
    inSpaceCard
      ? el.rounded(16)
      : !isCard
        ? el.rounded_full()
        : hasCallout
          ? el.rounded(14)
          : el.rounded(16)
  );

  const canPaint = typeof window !== "undefined" && typeof window.paint_path === "function";
  const rim = canPaint ? cachedRimPaths(width, height, radius) : null;

  if (g.dark) {
    const nwPeak = inSpaceCard ? g.spaceCardRimNwPeak : g.glassRimNwPeak;
    const sePeak = inSpaceCard ? g.spaceCardRimSePeak : g.glassRimSePeak;
    const rimTop = inSpaceCard ? g.spaceCardRimTop : g.glassRimTop;
    const rimBottom = inSpaceCard ? g.spaceCardRimBottom : g.glassRimBottom;
    const rimEdge = inSpaceCard ? g.spaceCardRimEdge : g.glassRimEdge;
    const rimSide = inSpaceCard ? g.spaceCardRimSide : g.glassRimSide;
    const fillBg = inSpaceCard ? g.spaceCardActiveBg : g.tabGlassBg;

    const layers = [
      // Subtle ambient lift shadow matching Rex's dark halo without a harsh black stripe.
      shape(div().absolute().top(1).bottom(-1).left(0).right(0).bg("#00000070").shadow_md().opacity(inSpaceCard ? 0.35 : 0.45)),
      shape(div().absolute().inset(0).bg(fillBg)),
    ];

    if (rim) {
      const { w, h } = rim;
      // Top-left specular arc (NW peak) -> cool subtle glass meniscus matching Rex's directional rim.
      layers.push(
        paintOverlay(
          rim.nw,
          Background.linear_gradient(135, Background.stop(nwPeak, 0.0), Background.stop(rimEdge, 1.0)),
          w,
          h
        )
      );
      // Bottom-right specular arc (SE peak) -> subtle warm-neutral glass catchlight.
      layers.push(
        paintOverlay(
          rim.se,
          Background.linear_gradient(315, Background.stop(sePeak, 0.0), Background.stop(rimEdge, 1.0)),
          w,
          h
        )
      );
      if (rim.top) layers.push(paintOverlay(rim.top, Background.solid(rimTop), w, h));
      if (rim.bottom) layers.push(paintOverlay(rim.bottom, Background.solid(rimBottom), w, h));
      if (rim.left) {
        layers.push(
          paintOverlay(
            rim.left,
            Background.linear_gradient(180, Background.stop(rimEdge, 0.0), Background.stop(rimSide, 1.0)),
            w,
            h
          )
        );
      }
      if (rim.right) {
        layers.push(
          paintOverlay(
            rim.right,
            Background.linear_gradient(180, Background.stop(rimSide, 0.0), Background.stop(rimEdge, 1.0)),
            w,
            h
          )
        );
      }
      // NE & SW 45° vanishing arcs: fade smoothly to 0% alpha right at the diagonal corners.
      layers.push(
        paintOverlay(
          rim.neOut,
          Background.linear_gradient(135, Background.stop(rimTop, 0.0), Background.stop("#ffffff00", 1.0)),
          w,
          h
        )
      );
      layers.push(
        paintOverlay(
          rim.neIn,
          Background.linear_gradient(135, Background.stop("#ffffff00", 0.0), Background.stop(rimSide, 1.0)),
          w,
          h
        )
      );
      layers.push(
        paintOverlay(
          rim.swOut,
          Background.linear_gradient(135, Background.stop("#ffffff00", 0.0), Background.stop(rimBottom, 1.0)),
          w,
          h
        )
      );
      layers.push(
        paintOverlay(
          rim.swIn,
          Background.linear_gradient(135, Background.stop(rimSide, 0.0), Background.stop("#ffffff00", 1.0)),
          w,
          h
        )
      );
    } else {
      layers.push(shape(div().absolute().inset(0).border_1().border_color(rimEdge)));
    }
    return layers;
  }

  // Light mode Rex Liquid Glass capsule: luminous glass surface + tight downward shadow
  // matching Rex MaterialStyles-BlendTheme.json (blurRadius: 3.5, offsetY: 1..1.5, opacity: 0.15)
  // without bleeding over adjacent rows, plus directional hairline rim fading cleanly at NE/SW.
  const lightFill = inSpaceCard ? g.spaceCardActiveBg : g.tabGlassBg;
  const layers = inSpaceCard
    ? [
        shape(div().absolute().top(1).bottom(-1).left(0).right(0).bg("#0000000c").shadow_sm().opacity(0.42)),
        shape(div().absolute().inset(0).bg(lightFill)),
      ]
    : [
        shape(div().absolute().top(1).bottom(-1).left(0).right(0).bg("#0000000a").shadow_sm().opacity(0.32)),
        shape(div().absolute().inset(0).bg(lightFill)),
      ];
  if (rim) {
    const { w, h } = rim;
    layers.push(paintOverlay(rim.nw, Background.solid(g.glassRimNwPeak), w, h));
    layers.push(paintOverlay(rim.se, Background.solid(g.glassRimSePeak), w, h));
    if (rim.top) layers.push(paintOverlay(rim.top, Background.solid(g.glassRimTop), w, h));
    if (rim.bottom) layers.push(paintOverlay(rim.bottom, Background.solid(g.glassRimBottom), w, h));
    if (rim.left) layers.push(paintOverlay(rim.left, Background.solid(g.glassRimSide), w, h));
    if (rim.right) layers.push(paintOverlay(rim.right, Background.solid(g.glassRimSide), w, h));
    layers.push(
      paintOverlay(
        rim.neOut,
        Background.linear_gradient(135, Background.stop(g.glassRimTop, 0.0), Background.stop("#ffffff00", 1.0)),
        w,
        h
      )
    );
    layers.push(
      paintOverlay(
        rim.neIn,
        Background.linear_gradient(135, Background.stop("#00000000", 0.0), Background.stop(g.glassRimSide, 1.0)),
        w,
        h
      )
    );
    layers.push(
      paintOverlay(
        rim.swOut,
        Background.linear_gradient(135, Background.stop("#00000000", 0.0), Background.stop(g.glassRimBottom, 1.0)),
        w,
        h
      )
    );
    layers.push(
      paintOverlay(
        rim.swIn,
        Background.linear_gradient(135, Background.stop(g.glassRimSide, 0.0), Background.stop("#00000000", 1.0)),
        w,
        h
      )
    );
  }
  return layers;
}
