#!/usr/bin/env bash
set -euo pipefail
# CPU pill contract: CPU/GPU/VRAM/RAM in one pill, no GHz readout, no
# separate RAM pill in any module list.
app="$HOME/.config/quickshell/StatusbarApp"
fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }
need() { grep -q "$2" "$1" || fail "$3"; }
ban() { grep -q "$2" "$1" && fail "$3"; return 0; }

[[ -f "$app/CpuModule.qml" ]] || fail "CpuModule.qml missing"
need "$app/CpuModule.qml" "mem_used" "CpuModule must parse RAM used from sysinfo cache"
need "$app/CpuModule.qml" "RAM" "CpuModule must display RAM in the pill"
ban "$app/CpuModule.qml" "GHz" "CPU clock-speed (GHz) readout must be removed"
ban "$app/StatusbarWindow.qml" '"mem", "gptquota"' "default right modules must not place a separate RAM pill"
ban "$app/config.json" '"mem", "gptquota"' "documented default right modules must not place a separate RAM pill"

python3 - "$HOME/.config/ml4w-statusbar/config.json" "$app/config.json" "$app/StatusbarWindow.qml" <<'PY' || fail "live config must not place a separate RAM pill"
import json, re, sys

def right_of(path, strip_comments=False):
    text = open(path).read()
    if strip_comments:
        text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    if path.endswith(".json"):
        return json.load(open(path)) if not strip_comments else json.loads(text)
    raise ValueError(path)

live = right_of(sys.argv[1])["modules"]["right"]
assert "mem" not in live, "mem still in live modules.right"
assert "quota" in live and live.index("quota") < live.index("cpu"), "grouped quota pill must sit before CPU pill"
assert "goquota" not in live and "gptquota" not in live, "individual quota pills must be replaced by the group"

docs = re.sub(r"/\*.*?\*/", "", open(sys.argv[2]).read(), flags=re.S)
docs_right = json.loads(docs)["modules"]["right"]
assert docs_right.index("quota") < docs_right.index("cpu"), "docs defaults must place grouped quota before CPU"

window = open(sys.argv[3]).read()
m = re.search(r'"right": \[([^\]]+)\]', window)
defaults_right = re.findall(r'"(\w+)"', m.group(1)) if m else []
assert defaults_right.index("quota") < defaults_right.index("cpu"), "built-in defaults must place grouped quota before CPU"
PY

need "$app/WorkspacesModule.qml" "autoHideIds: \[2, 7, 8, 9\]" "empty workspace 8 (F1:others) must auto-hide like 2/7/9"
[[ -f "$app/QuotaGroupModule.qml" ]] || fail "QuotaGroupModule.qml missing (grouped quota pill)"
need "$app/QuotaGroupModule.qml" 'Quota.gptSegments.*state.gptPrefs' "grouped pill must derive GPT segments from local preferences"
need "$app/QuotaGroupModule.qml" 'Quota.gptGroupText(group.gptSegments)' "grouped pill must render each derived GPT account in the compact label"
need "$app/QuotaGroupModule.qml" '"Go"' "grouped pill must carry the Go segment"
need "$app/CpuModule.qml" '"% ·"' "CPU percent must carry the dot separator like later segments"
need "$app/QuotaFormat.js" "function weeklyAvailable" "quota display must compute available (remaining) percent"
need "$app/QuotaPanel.qml" "availableText" "quota popup must show available percent, not used"
need "$app/QuotaPanel.qml" "p.accounts" "quota popup must list every GPT account when present"
need "$app/QuotaPanel.qml" "setGptPill" "quota popup must expose per-account pill toggles"
need "$app/QuotaPanel.qml" "setProviderPill" "quota popup must expose Go and Muse pill toggles"
need "$app/QuotaPanel.qml" "pillOn" "toggle must reflect local prefs immediately, not stale cache pill flag"
gpt_toggle=$(sed -n '/function setGptPill(/,/^    }/p' "$app/QuotaState.qml")
provider_toggle=$(sed -n '/function setProviderPill(/,/^    }/p' "$app/QuotaState.qml")
save_prefs=$(sed -n '/function savePillPrefs(/,/^    }/p' "$app/QuotaState.qml")
grep -Fq 'state.gptPrefs = next' <<<"$gpt_toggle" || fail "GPT toggle must update local preferences immediately"
grep -Fq 'state.providerPrefs = next' <<<"$provider_toggle" || fail "provider toggle must update local preferences immediately"
for toggle_body in "$gpt_toggle" "$provider_toggle"; do
    grep -Fq 'state.savePillPrefs()' <<<"$toggle_body" || fail "toggle must save local preferences"
done
grep -Fq 'prefsFile.setText(' <<<"$save_prefs" || fail "preference save must write to disk"
if grep -Eq 'refresh\(|collectProc' <<<"$gpt_toggle$provider_toggle$save_prefs"; then
    fail "toggles must not launch a collector refresh"
fi
need "$app/QuotaState.qml" "ai-quota-prefs.json" "QuotaState must persist GPT pill toggles"
need "$app/QuotaGroupModule.qml" "availableText" "grouped quota pill must show available percent, not used"
ban "$app/CpuModule.qml" "Layout.leftMargin: 4" "segment gap must stay the uniform row spacing, no extra left margin"

echo "PASS: cpu ram merge contract"
