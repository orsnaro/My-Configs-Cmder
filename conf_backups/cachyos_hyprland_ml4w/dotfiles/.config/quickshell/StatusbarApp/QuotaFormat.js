// Pure helpers for ai-quota cache data (see ~/.local/bin/ai-quota-collect).
// Windows carry reset_at in Unix seconds; expiry is judged against nowMs.

function windowExpired(win, nowMs) {
  if (win === null || win === undefined) {
    return true;
  }
  if (typeof win.reset_at !== "number" || !Number.isFinite(win.reset_at)) {
    return false;
  }
  return win.reset_at * 1000 <= nowMs;
}

function windowPercent(provider, nowMs, windowId) {
  if (
    provider === null || provider === undefined ||
    !Array.isArray(provider.windows)
  ) {
    return null;
  }
  for (const win of provider.windows) {
    if (
      win && win.id === windowId && !windowExpired(win, nowMs) &&
      typeof win.used_percent === "number" && Number.isFinite(win.used_percent)
    ) {
      return win.used_percent;
    }
  }
  return null;
}

function weeklyPercent(provider, nowMs) {
  return windowPercent(provider, nowMs, "weekly");
}

function gptPillEnabled(account, prefs) {
  const local = prefs && account.key ? prefs[account.key] : undefined;
  return typeof local === "boolean" ? local : account.pill !== false;
}

function gptShortLabel(label) {
  if (typeof label !== "string") {
    return "";
  }
  const bracket = label.match(/\(([^)]+)\)(?:\s+(\d+))?/);
  const base = bracket ? bracket[1] : label;
  const trimmed = base.trim().replace(/^shared:\s*/i, "").replace(/\s+/g, " ");
  if (
    !trimmed ||
    /^(?:openai|chatgpt|auth\.json|codex|env|gpt(?: \d+)?)$/i.test(trimmed)
  ) {
    return "";
  }
  // A trailing number names the second account of the same login. Keep it
  // outside the truncation so two long names never collapse into one label.
  const tail = trimmed.match(/^(.*\S)\s+(\d+)$/);
  const suffix = tail
    ? " " + tail[2]
    : (bracket && bracket[2] ? " " + bracket[2] : "");
  const core = tail ? tail[1] : trimmed;
  const chars = Array.from(core);
  const limit = 18 - Array.from(suffix).length;
  const shown = chars.length > limit
    ? chars.slice(0, Math.max(1, limit - 1)).join("") + "…"
    : core;
  return shown + suffix;
}

// deno-lint-ignore no-unused-vars -- imported by QuotaGroupModule.qml
function gptSegments(provider, prefs, nowMs, windowId) {
  if (!provider) {
    return [];
  }
  const selectedWindow = windowId === undefined ? "weekly" : windowId;
  if (!("accounts" in provider)) {
    const usedPercent = windowPercent(provider, nowMs, selectedWindow);
    return usedPercent === null
      ? []
      : [{ label: "GPT", usedPercent, stale: provider.status === "stale" }];
  }
  if (!Array.isArray(provider.accounts)) {
    return [];
  }

  // Count even hidden rows so a duplicate's label stays put when its peer is toggled.
  const labels = provider.accounts.map((a) => gptShortLabel(a && a.label));
  const counts = Object.create(null);
  for (const label of labels) {
    const key = label.toLowerCase();
    counts[key] = (counts[key] || 0) + 1;
  }
  const segments = [];
  provider.accounts.forEach((account, i) => {
    if (!account || !gptPillEnabled(account, prefs)) {
      return;
    }
    const usedPercent = windowPercent(account, nowMs, selectedWindow);
    if (usedPercent !== null) {
      const label = labels[i];
      segments.push({
        label: label && counts[label.toLowerCase()] === 1
          ? label
          : "GPT " + (i + 1),
        usedPercent,
        stale: account.status === "stale",
        active: account.active === true,
      });
    }
  });
  return segments;
}

// deno-lint-ignore no-unused-vars -- imported by QuotaPanel.qml
function resetIn(resetAtSec, nowMs) {
  if (typeof resetAtSec !== "number" || !Number.isFinite(resetAtSec)) {
    return "—";
  }
  const diffSec = Math.floor((resetAtSec * 1000 - nowMs) / 1000);
  if (diffSec <= 0) {
    return "expired";
  }
  const days = Math.floor(diffSec / 86400);
  const hours = Math.floor((diffSec % 86400) / 3600);
  const mins = Math.floor((diffSec % 3600) / 60);
  if (days > 0) {
    return days + "d " + hours + "h";
  }
  if (hours > 0) {
    return mins > 0 ? hours + "h " + mins + "m" : hours + "h";
  }
  return mins + "m";
}

function pctText(value) {
  if (typeof value !== "number" || !Number.isFinite(value)) {
    return "—";
  }
  return Math.round(value) + "%";
}

// Display is available (remaining) percent: 100 - used. Null stays null so
// collapsed/unknown states never render a fabricated number.
// deno-lint-ignore no-unused-vars -- imported by tests/quota_format.qml
function weeklyAvailable(provider, nowMs) {
  const used = weeklyPercent(provider, nowMs);
  return used === null ? null : 100 - used;
}

function availableText(usedPercent) {
  if (typeof usedPercent !== "number" || !Number.isFinite(usedPercent)) {
    return "—";
  }
  return pctText(100 - usedPercent);
}

// deno-lint-ignore no-unused-vars -- imported by QuotaGroupModule.qml
function gptGroupText(segments) {
  const readings = segments.map(
    (segment) =>
      segment.label.replace(/^GPT (\d+)$/, "#$1") +
      (segment.active ? "*" : "") + " " +
      availableText(segment.usedPercent) +
      (segment.stale ? "?" : ""),
  );
  if (readings.length === 0) {
    return "";
  }
  if (readings.length === 1 && segments[0].label === "GPT") {
    return readings[0];
  }
  return "GPT(" + readings.join(" ") + ")";
}
