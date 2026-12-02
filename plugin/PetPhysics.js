// Pure JS helpers for detached desktop pet physics, bar-aware bounds, and settings normalization.
.pragma library

function isValidPetPhysicsMode(mode) {
  return mode === "perch" || mode === "free";
}

function normalizePetPhysicsMode(mode) {
  return mode === "perch" ? "perch" : "free";
}

function isValidPetPerchedEdge(edge) {
  return edge === "top" || edge === "left" || edge === "right" || edge === "bottom";
}

function normalizePetPerchedEdge(edge) {
  return isValidPetPerchedEdge(edge) ? edge : "bottom";
}

function clampNumber(val, minVal, maxVal) {
  if (maxVal < minVal) return minVal;
  if (val < minVal) return minVal;
  if (val > maxVal) return maxVal;
  return val;
}

function computePetBounds(width, height, petSize, barOffsets) {
  var bars = barOffsets || {};
  var left = Math.max(0, bars.left || 0);
  var right = Math.max(left, (width || 0) - (petSize || 0) - Math.max(0, bars.right || 0));
  var top = Math.max(0, bars.top || 0);
  var bottom = Math.max(top, (height || 0) - (petSize || 0) - Math.max(0, bars.bottom || 0));
  return { left: left, right: right, top: top, bottom: bottom };
}

function computeStepDt(lastMs, nowMs) {
  var dt = lastMs > 0 ? ((nowMs - lastMs) / 1000.0) : 0.016;
  return clampNumber(dt, 0.008, 0.05);
}

function resolveBarThickness(bar, screenName, edgeName, fallbackHorizontal, fallbackVertical) {
  if (!bar || bar.barHidden === true) return 0;
  var pos = bar.position ? String(bar.position) : "";
  if (pos !== edgeName) return 0;
  if (bar.barSizes && screenName && typeof bar.barSizes[screenName] === "number" && bar.barSizes[screenName] > 0) {
    return Math.round(bar.barSizes[screenName]);
  }
  if (typeof bar.barSize === "number" && bar.barSize > 0) {
    return Math.round(bar.barSize);
  }
  if (edgeName === "top" || edgeName === "bottom") {
    if (typeof bar.height === "number" && bar.height > 0) return Math.round(bar.height);
    return fallbackHorizontal || 0;
  }
  if (typeof bar.width === "number" && bar.width > 0) return Math.round(bar.width);
  return fallbackVertical || 0;
}

function detectPerchEdgeLatch(x, y, bounds, thresholdPx) {
  var threshold = typeof thresholdPx === "number" && thresholdPx > 0 ? thresholdPx : 24;
  var distTop = y - bounds.top;
  var distLeft = x - bounds.left;
  var distRight = bounds.right - x;
  var bestEdge = "";
  var bestDist = threshold + 1;

  if (distTop <= threshold && distTop < bestDist) {
    bestEdge = "top";
    bestDist = distTop;
  }
  if (distLeft <= threshold && distLeft < bestDist) {
    bestEdge = "left";
    bestDist = distLeft;
  }
  if (distRight <= threshold && distRight < bestDist) {
    bestEdge = "right";
    bestDist = distRight;
  }
  return bestEdge;
}

function stepFreeInertia(x, y, vx, vy, dt, bounds) {
  var freeDrag = Math.pow(0.84, dt * 60.0);
  var nextVx = vx * freeDrag;
  var nextVy = vy * freeDrag;
  var nextX = x + nextVx * dt;
  var nextY = y + nextVy * dt;

  if (nextX <= bounds.left || nextX >= bounds.right) {
    nextX = clampNumber(nextX, bounds.left, bounds.right);
    nextVx = 0;
  }
  if (nextY <= bounds.top || nextY >= bounds.bottom) {
    nextY = clampNumber(nextY, bounds.top, bounds.bottom);
    nextVy = 0;
  }
  return { x: nextX, y: nextY, vx: nextVx, vy: nextVy };
}

function stepPerchGravity(x, y, vx, vy, dt, bounds) {
  var nextVy = vy + 1800.0 * dt;
  var nextVx = vx * Math.pow(0.92, dt * 60.0);
  var nextX = x + nextVx * dt;
  var nextY = y + nextVy * dt;

  if (nextX <= bounds.left) {
    nextX = bounds.left;
    nextVx = Math.abs(nextVx) * 0.4;
  } else if (nextX >= bounds.right) {
    nextX = bounds.right;
    nextVx = -Math.abs(nextVx) * 0.4;
  }

  if (nextY < bounds.top) {
    nextY = bounds.top;
    if (nextVy < 0) nextVy = 0;
  }

  if (nextY >= bounds.bottom) {
    return { x: nextX, y: bounds.bottom, vx: 0, vy: 0, landed: true };
  }
  return { x: nextX, y: nextY, vx: nextVx, vy: nextVy, landed: false };
}

function rectsOverlap(a, b) {
  return a.x < b.x + b.width && a.x + a.width > b.x && a.y < b.y + b.height && a.y + a.height > b.y;
}

function overlapArea(a, b) {
  var ox = Math.max(0, Math.min(a.x + a.width, b.x + b.width) - Math.max(a.x, b.x));
  var oy = Math.max(0, Math.min(a.y + a.height, b.y + b.height) - Math.max(a.y, b.y));
  return ox * oy;
}

function computeSmartAnchorRect(avatarRect, popupWidth, popupHeight, viewportRect, gapPx) {
  var gap = typeof gapPx === "number" && isFinite(gapPx) && gapPx >= 0 ? gapPx : 10;
  var vLeft = viewportRect ? viewportRect.left : 0;
  var vTop = viewportRect ? viewportRect.top : 0;
  var vRight = viewportRect ? viewportRect.right : 1280;
  var vBottom = viewportRect ? viewportRect.bottom : 720;
  var viewW = Math.max(1, vRight - vLeft);
  var viewH = Math.max(1, vBottom - vTop);

  var pw = Math.min(Math.max(1, popupWidth || 1), viewW);
  var ph = Math.min(Math.max(1, popupHeight || 1), viewH);

  var avatar = {
    x: avatarRect ? avatarRect.x : vLeft,
    y: avatarRect ? avatarRect.y : vTop,
    width: avatarRect ? avatarRect.width : 56,
    height: avatarRect ? avatarRect.height : 56
  };

  var acx = avatar.x + avatar.width / 2;
  var acy = avatar.y + avatar.height / 2;
  var vcx = (vLeft + vRight) / 2;
  var vcy = (vTop + vBottom) / 2;

  var prefH = acx <= vcx ? "right" : "left";
  var prefV = acy <= vcy ? "bottom" : "top";
  var altH = prefH === "right" ? "left" : "right";
  var altV = prefV === "bottom" ? "top" : "bottom";

  var maxX = Math.max(vLeft, vRight - pw);
  var maxY = Math.max(vTop, vBottom - ph);

  function verticalCandidate(hDir, vDir) {
    var x = hDir === "right" ? avatar.x : (avatar.x + avatar.width - pw);
    x = clampNumber(x, vLeft, maxX);
    var y = vDir === "bottom" ? (avatar.y + avatar.height + gap) : (avatar.y - gap - ph);
    return { x: x, y: y, width: pw, height: ph, quadrant: vDir + "-" + hDir };
  }

  function horizontalCandidate(hDir, vDir) {
    var x = hDir === "right" ? (avatar.x + avatar.width + gap) : (avatar.x - gap - pw);
    var y = vDir === "bottom" ? avatar.y : (avatar.y + avatar.height - ph);
    y = clampNumber(y, vTop, maxY);
    return { x: x, y: y, width: pw, height: ph, quadrant: vDir + "-" + hDir };
  }

  var candidates = [
    verticalCandidate(prefH, prefV),
    horizontalCandidate(prefH, prefV),
    verticalCandidate(prefH, altV),
    horizontalCandidate(altH, prefV),
    verticalCandidate(altH, altV),
    horizontalCandidate(altH, altV)
  ];

  for (var i = 0; i < candidates.length; i++) {
    var c = candidates[i];
    var inBounds = c.x >= vLeft && (c.x + pw) <= vRight && c.y >= vTop && (c.y + ph) <= vBottom;
    if (inBounds && !rectsOverlap(c, avatar)) {
      return {
        x: Math.round(c.x),
        y: Math.round(c.y),
        quadrant: c.quadrant
      };
    }
  }

  // Fallback for ultra-constrained viewports: stay strictly within bounds with minimal avatar overlap
  var best = null;
  var bestOverlap = Infinity;
  for (var j = 0; j < candidates.length; j++) {
    var fc = candidates[j];
    var clamped = { x: clampNumber(fc.x, vLeft, maxX), y: clampNumber(fc.y, vTop, maxY), width: pw, height: ph };
    var area = overlapArea(clamped, avatar);
    if (area < bestOverlap) {
      bestOverlap = area;
      best = { x: Math.round(clamped.x), y: Math.round(clamped.y), quadrant: fc.quadrant };
    }
  }
  return best || { x: Math.round(vLeft), y: Math.round(vTop), quadrant: prefV + "-" + prefH };
}
