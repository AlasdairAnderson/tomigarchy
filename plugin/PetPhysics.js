// Pure JS helpers for detached desktop pet physics, bar-aware bounds, and settings normalization.
.pragma library

function isValidPetPhysicsMode(mode) {
  return mode === "perch" || mode === "free";
}

function normalizePetPhysicsMode(mode) {
  return mode === "free" ? "free" : "perch";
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
