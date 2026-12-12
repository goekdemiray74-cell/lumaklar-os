#!/usr/bin/env bash
set -euo pipefail
PASS=0
FAIL=0
pass() { echo "[PASS] $1"; PASS=$((PASS + 1)); }
fail() { echo "[FAIL] $1" >&2; FAIL=$((FAIL + 1)); }
# Bash-native substring check: avoids piping captured command output into
# `grep -q`, which can SIGPIPE the writer (grep -q exits as soon as it
# matches) and trip `set -o pipefail` with a false failure even though the
# pattern was present.
contains() { [[ "$1" == *"$2"* ]]; }

for bin in bwrap flatpak desktop-file-validate file jq lumaklar-bootlock lumaklar-sandbox-run lumaklar-spotlight lumaklar-check lumaklar-gast lumaklar-butler lumaklar-macbook-helper lumaklar-defaults-lock lumaklar-turbo lumaklar-pur lumaklar-rollback-gui lumaklar-ai lumaklar-ai-sandbox lumaklar-ai-bridge lumaklar-update; do
  command -v "$bin" >/dev/null 2>&1 && pass "Binary: $bin" || fail "Missing: $bin"
done
if [[ -f /usr/lib/systemd/system/plasmalogin.service ]] || command -v plasmalogin >/dev/null 2>&1 || [[ -f /usr/lib/systemd/system/sddm.service ]] || command -v sddm >/dev/null 2>&1; then
  pass "Display manager service present (plasmalogin/sddm)"
else
  fail "Missing display manager (plasmalogin/sddm)"
fi
(command -v startplasma-wayland >/dev/null 2>&1 || command -v plasmashell >/dev/null 2>&1) \
  && pass "Plasma Wayland session binary present" || fail "Missing Plasma Wayland binary"

grep -q "User=familie" /etc/plasmalogin.conf.d/autologin.conf && grep -q "Session=plasma.desktop" /etc/plasmalogin.conf.d/autologin.conf \
  && grep -q "User=familie" /etc/sddm.conf.d/autologin.conf \
  && pass "Passwordless Wayland autologin configured (plasmalogin + sddm)" || fail "Autologin config invalid"

grep -q "sockets=wayland;!x11;!fallback-x11" /etc/flatpak/overrides/global \
  && grep -q "filesystems=!host;!home;" /etc/flatpak/overrides/global \
  && pass "Flatpak global Wayland/home isolation OK" || fail "Flatpak global override invalid"

grep -q "sockets=wayland;fallback-x11;pulseaudio" /etc/flatpak/overrides/com.usebottles.bottles \
  && pass "Flatpak Bottles XWayland+audio override OK" || fail "Bottles override missing"

grep -q "kernel.kptr_restrict = 2" /etc/sysctl.d/99-lumaklar-hardening.conf \
  && pass "Kernel sysctl hardening OK" || fail "Sysctl hardening missing"

grep -q "DNSOverTLS=opportunistic" /etc/systemd/resolved.conf.d/10-lumaklar-dns.conf \
  && grep -q "FallbackDNS=9.9.9.9" /etc/systemd/resolved.conf.d/10-lumaklar-dns.conf \
  && pass "Quad9 DNS-over-TLS + FallbackDNS configured" || fail "DNS-over-TLS missing"

grep -q "AutomaticUpdatePolicy=stage" /etc/rpm-ostreed.conf \
  && pass "Staged zero-interruption updates configured" || fail "Staged updates missing"

grep -q "SingleClick=false" /etc/xdg/kdeglobals \
  && grep -q "FreeFloating=true" /etc/xdg/krunnerrc \
  && grep -q "First Use=false" /etc/xdg/kwalletrc \
  && grep -q "NaturalScroll=false" /etc/xdg/kcminputrc \
  && pass "KDE Windows double-click + Spotlight + KWallet + Mouse scroll split OK" || fail "KDE defaults missing"

grep -q "compression-algorithm = zstd" /etc/systemd/zram-generator.conf \
  && pass "ZRAM zstd OK" || fail "ZRAM invalid"

grep -q "pkexec" /usr/bin/lumaklar-bootlock \
  && pass "lumaklar-bootlock uses pkexec for non-wheel users" || fail "lumaklar-bootlock missing pkexec"

for s in /usr/bin/lumaklar-sandbox-run /usr/bin/lumaklar-bootlock /usr/bin/lumaklar-spotlight /usr/bin/lumaklar-check /usr/bin/lumaklar-gast /usr/bin/lumaklar-butler /usr/bin/lumaklar-macbook-helper /usr/bin/lumaklar-defaults-lock /usr/bin/lumaklar-turbo /usr/bin/lumaklar-pur /usr/bin/lumaklar-rollback-gui /usr/bin/lumaklar-ai /usr/bin/lumaklar-ai-sandbox /usr/bin/lumaklar-ai-bridge /usr/bin/lumaklar-update; do
  bash -n "$s" && pass "Syntax OK: $s" || fail "Syntax error: $s"
done

python3 -m py_compile /usr/libexec/lumaklar-ai-bridge.py \
  && pass "Python syntax OK: /usr/libexec/lumaklar-ai-bridge.py" || fail "Python syntax error: lumaklar-ai-bridge.py"

# AT-SPI2 Agent Bridge: this headless test container has no display/session
# bus, so we cannot verify real click/type behavior here (that needs a
# booted LumaKlar session). What we CAN and must verify: the bridge never
# crashes with a raw Python traceback when there is no graphical session -
# it must fail gracefully with a clear German message instead.
BRIDGE_STATUS_OUT="$(su -s /bin/bash familie -c "lumaklar-ai-bridge status" 2>&1 || true)"
if contains "${BRIDGE_STATUS_OUT,,}" "traceback"; then
  fail "lumaklar-ai-bridge crashed instead of degrading gracefully: $BRIDGE_STATUS_OUT"
else
  pass "lumaklar-ai-bridge degrades gracefully without a graphical session"
fi

# click/type must stay refused (pending the security redesign) both via the
# bash wrapper and when the Python script is invoked directly, so a bypass
# of one entry point can't silently re-enable them.
BRIDGE_CLICK_RC=0
su -s /bin/bash familie -c "lumaklar-ai-bridge click 0.0" >/tmp/bridge_click_out 2>&1 || BRIDGE_CLICK_RC=$?
BRIDGE_CLICK_OUT="$(cat /tmp/bridge_click_out)"; rm -f /tmp/bridge_click_out
if [[ "$BRIDGE_CLICK_RC" -ne 0 ]] && contains "$BRIDGE_CLICK_OUT" "deaktiviert"; then
  pass "lumaklar-ai-bridge click refused via wrapper"
else
  fail "lumaklar-ai-bridge click was NOT refused (rc=$BRIDGE_CLICK_RC): $BRIDGE_CLICK_OUT"
fi

BRIDGE_PY_CLICK_RC=0
su -s /bin/bash familie -c "python3 /usr/libexec/lumaklar-ai-bridge.py click 0.0" >/tmp/bridge_py_click_out 2>&1 || BRIDGE_PY_CLICK_RC=$?
BRIDGE_PY_CLICK_OUT="$(cat /tmp/bridge_py_click_out)"; rm -f /tmp/bridge_py_click_out
if [[ "$BRIDGE_PY_CLICK_RC" -ne 0 ]] && contains "$BRIDGE_PY_CLICK_OUT" "deaktiviert"; then
  pass "lumaklar-ai-bridge.py click refused even when called directly"
else
  fail "lumaklar-ai-bridge.py click was NOT refused (rc=$BRIDGE_PY_CLICK_RC): $BRIDGE_PY_CLICK_OUT"
fi

for d in /usr/share/applications/lumaklar-*.desktop; do
  desktop-file-validate "$d" && pass "Desktop entry OK: $(basename "$d")" || fail "Invalid desktop: $d"
done

[[ -x /usr/share/kio/servicemenus/lumaklar-sandbox.desktop ]] \
  && grep -q "Type=Service" /usr/share/kio/servicemenus/lumaklar-sandbox.desktop \
  && grep -q "Actions=runSandboxed;runSandboxedNet;" /usr/share/kio/servicemenus/lumaklar-sandbox.desktop \
  && grep -q 'Exec=lumaklar-sandbox-run "%f"' /usr/share/kio/servicemenus/lumaklar-sandbox.desktop \
  && pass "KDE Plasma 6 Dolphin Quarantine ServiceMenu OK" || fail "Dolphin ServiceMenu invalid"

[[ -x /usr/share/kio/servicemenus/lumaklar-check.desktop ]] \
  && grep -q "Type=Service" /usr/share/kio/servicemenus/lumaklar-check.desktop \
  && grep -q 'Exec=lumaklar-check --gui "%f"' /usr/share/kio/servicemenus/lumaklar-check.desktop \
  && pass "KDE Plasma 6 Dolphin X-Ray ServiceMenu OK" || fail "Dolphin X-Ray ServiceMenu invalid"

id familie >/dev/null 2>&1 || systemd-sysusers /usr/lib/sysusers.d/lumaklar-familie.conf
FAM_UID="$(id -u familie 2>/dev/null || echo 0)"
FAM_GROUPS=" $(id -nG familie 2>&1 || true) "
[[ "$FAM_UID" -ge 1000 ]] && [[ "$FAM_GROUPS" != *" wheel "* ]] \
  && pass "Standard user 'familie' has regular desktop UID ($FAM_UID >= 1000, non-wheel)" || fail "User 'familie' UID/group invalid (uid=$FAM_UID, groups=$FAM_GROUPS)"

mkdir -p /var/home/familie /home/familie
chown -R familie:familie /var/home/familie /home/familie 2>/dev/null || chown -R familie:familie /home/familie

lumaklar-bootlock off
[[ ! -f /etc/plasmalogin.conf.d/autologin.conf && -f /etc/plasmalogin.conf.d/autologin.conf.disabled && ! -f /etc/sddm.conf.d/autologin.conf ]] \
  && pass "Bootlock OFF works (plasmalogin + sddm)" || fail "Bootlock OFF failed"
lumaklar-bootlock on
[[ -f /etc/plasmalogin.conf.d/autologin.conf && -f /etc/sddm.conf.d/autologin.conf ]] \
  && pass "Bootlock ON works (plasmalogin + sddm)" || fail "Bootlock ON failed"

su -s /bin/bash familie -c "lumaklar-spotlight"
[[ -f /home/familie/.local/state/lumaklar/current_wallpaper.json ]] \
  && pass "Spotlight gimmick OK" || fail "Spotlight failed"

chmod 1777 /tmp || true
rm -rf /tmp/lumaklar-sandbox.* /home/familie/.cache/lumaklar-sandbox.*
mkdir -p /home/familie/Dokumente /home/familie/.ssh
echo "GEHEIM" > /home/familie/Dokumente/steuer.txt
echo "KEY" > /home/familie/.ssh/id_rsa
chown -R familie:familie /home/familie
printf '#!/usr/bin/env bash\n[[ -f "$HOME/Dokumente/steuer.txt" || -f "$HOME/.ssh/id_rsa" ]] && echo LEAK && exit 2\n[[ "${APPIMAGE_EXTRACT_AND_RUN:-}" == "1" ]] || { echo NO_APPIMAGE_ENV; exit 3; }\necho ISOLATED_OK\n' > /tmp/probe.sh
chmod 0755 /tmp/probe.sh
OUT="$(su -s /bin/bash familie -c "lumaklar-sandbox-run /tmp/probe.sh" 2>&1 || true)"
rm -f /tmp/probe.sh /home/familie/Dokumente/steuer.txt /home/familie/.ssh/id_rsa
contains "$OUT" "ISOLATED_OK" && pass "Bubblewrap quarantine blocked Dokumente/.ssh leak & set AppImage env" || fail "Quarantine failed: $OUT"

LEFTOVERS="$( (find /tmp -maxdepth 1 -name 'lumaklar-sandbox.*' 2>/dev/null; [[ -d /home/familie/.cache ]] && find /home/familie/.cache -maxdepth 1 -name 'lumaklar-sandbox.*' 2>/dev/null || true) | wc -l )"
[[ "$LEFTOVERS" -eq 0 ]] && pass "Sandbox temp dir cleaned up after exit (no exec/trap leak)" || fail "Sandbox left $LEFTOVERS temp dir(s) behind"

# v0.4 Functional Test 1: Datei-Roentgenblick (ROT on fake double-ext, GRUEN on plain text)
echo "fake" > /tmp/Rechnung.pdf.exe
echo "Hallo Familie" > /tmp/notiz.txt
CHECK_RED="$(lumaklar-check /tmp/Rechnung.pdf.exe 2>&1 || true)"
CHECK_GRN="$(lumaklar-check /tmp/notiz.txt 2>&1 || true)"
rm -f /tmp/Rechnung.pdf.exe /tmp/notiz.txt
contains "$CHECK_RED" "AMPEL: ROT" && contains "$CHECK_GRN" "AMPEL: GRUEN" \
  && pass "lumaklar-check detected fake double-extension (ROT) and safe text (GRUEN)" || fail "lumaklar-check failed: RED=$CHECK_RED GRN=$CHECK_GRN"

# v0.4 Functional Test 2: Spurenlose Gaeste-Kapsel dry-run + cleanup
GAST_OUT="$(su -s /bin/bash familie -c "lumaklar-gast --dry-run" 2>&1 || true)"
GAST_LEFTOVERS="$( (find /tmp -maxdepth 1 -name 'lumaklar-gast.*' 2>/dev/null; [[ -d /home/familie/.cache ]] && find /home/familie/.cache -maxdepth 1 -name 'lumaklar-gast.*' 2>/dev/null || true) | wc -l )"
contains "$GAST_OUT" "GUEST_CAPSULE_READY:" && [[ "$GAST_LEFTOVERS" -eq 0 ]] \
  && pass "lumaklar-gast ephemeral guest capsule ready & zero leftovers" || fail "lumaklar-gast failed: $GAST_OUT (leftovers=$GAST_LEFTOVERS)"

# v0.4 Functional Test 3: Schreibtisch-Butler sort + 1-click --undo + skips active downloads
BDIR="/tmp/lumaklar-butler-test"
rm -rf "$BDIR"
mkdir -p "$BDIR"
touch "$BDIR/rechnung.pdf" "$BDIR/urlaub.jpg" "$BDIR/setup.exe" "$BDIR/laufend.crdownload"
chown -R familie:familie "$BDIR"
su -s /bin/bash familie -c "lumaklar-butler --dir '$BDIR'" >/dev/null
if [[ -f "$BDIR/Dokumente & PDFs/rechnung.pdf" && -f "$BDIR/Bilder & Fotos/urlaub.jpg" && -f "$BDIR/Programme & Installer/setup.exe" && -f "$BDIR/laufend.crdownload" ]]; then
  su -s /bin/bash familie -c "lumaklar-butler --undo" >/dev/null
  if [[ -f "$BDIR/rechnung.pdf" && -f "$BDIR/urlaub.jpg" && -f "$BDIR/setup.exe" ]]; then
    pass "lumaklar-butler sorted files, skipped .crdownload, and restored 100% via --undo"
  else
    fail "lumaklar-butler --undo did not restore all files"
  fi
else
  fail "lumaklar-butler sorting failed"
fi
rm -rf "$BDIR"

# v0.4 Functional Test 4: MacBook Air Hardware-Helper
MACBOOK_OUT="$(lumaklar-macbook-helper --status 2>&1 || true)"
contains "$MACBOOK_OUT" "LumaKlar Hardware-Check" \
  && pass "lumaklar-macbook-helper --status OK" || fail "lumaklar-macbook-helper failed: $MACBOOK_OUT"

# v0.6 Broadcom-WLAN-Treiber passend zum Image-Kernel
IMG_KVER="$(rpm -q kernel-core --qf '%{VERSION}-%{RELEASE}.%{ARCH}')"
modinfo -k "$IMG_KVER" wl >/dev/null 2>&1 \
  && pass "Broadcom wl driver present for $IMG_KVER" || fail "Broadcom wl driver missing for $IMG_KVER"

# v0.7 Browser im Image, keine M365-Eintraege mehr
command -v firefox >/dev/null 2>&1 && [[ -f /usr/share/applications/org.mozilla.firefox.desktop ]] \
  && jq -e .policies /etc/firefox/policies/policies.json >/dev/null \
  && pass "Firefox built into image with policies" || fail "Firefox or its policies missing"
if ls /usr/share/applications/lumaklar-{word,excel,outlook,powerpoint}.desktop >/dev/null 2>&1; then
  fail "M365 launchers still present"
else
  pass "M365 launchers removed"
fi

su -s /bin/bash familie -c "/usr/libexec/lumaklar-desktop-icon" >/dev/null 2>&1 \
  && find /home/familie -maxdepth 2 -name lumaklar-update.desktop | grep -q . \
  && pass "One-click update icon placed on desktop" || fail "Update desktop icon missing"

# v0.7 KDE-Brieftasche ab Werk aus, per Schalter aktivierbar
BT_OUT="$(su -s /bin/bash familie -c "lumaklar-brieftasche on && lumaklar-brieftasche status && lumaklar-brieftasche off && lumaklar-brieftasche status" 2>&1 || true)"
grep -q "^Enabled=false" /etc/xdg/kwalletrc && contains "$BT_OUT" "Brieftasche: ein" && contains "$BT_OUT" "Brieftasche: aus" \
  && pass "KWallet off by default, opt-in switch works" || fail "KWallet switch failed: $BT_OUT"

# v0.7 Uhrzeit/Zeitzone ohne Passwort: Regel vorhanden und Aktionsnamen gueltig
ZEIT_FEHLT=""
for a in org.freedesktop.timedate1.set-time org.freedesktop.timedate1.set-timezone org.freedesktop.timedate1.set-ntp org.kde.kcontrol.kcmclock.save; do
  grep -rq "id=\"$a\"" /usr/share/polkit-1/actions || ZEIT_FEHLT+=" $a"
done
[[ -f /etc/polkit-1/rules.d/49-lumaklar-zeit.rules && -z "$ZEIT_FEHLT" ]] \
  && pass "Time settings rule present, action ids valid" || fail "Time settings rule broken, unknown actions:$ZEIT_FEHLT"

# v0.7 Bildschirmsperre ab Werk aus
[[ "$(grep -cE '^(Autolock|LockOnResume|LockOnStart)=false' /etc/xdg/kscreenlockerrc)" -eq 3 ]] \
  && pass "Screen lock disabled by default" || fail "Screen lock defaults missing"

# v0.5 Functional Test 5: Standard-Apps-Tresor (save -> overwrite -> restore)
su -s /bin/bash familie -c 'mkdir -p ~/.config && printf "[Default Applications]\nx-scheme-handler/https=com.microsoft.Edge.desktop\n" > ~/.config/mimeapps.list && lumaklar-defaults-lock save && echo "BROKEN" > ~/.config/mimeapps.list && lumaklar-defaults-lock restore' >/dev/null
grep -q "com.microsoft.Edge.desktop" /home/familie/.config/mimeapps.list \
  && pass "lumaklar-defaults-lock saved & restored default apps vault" || fail "lumaklar-defaults-lock failed"

# v0.5 Functional Test 6: Alte-Hardware-Turbo & Pur-Modus
TURBO_OUT="$(su -s /bin/bash familie -c "lumaklar-turbo --on && lumaklar-turbo --status && lumaklar-turbo --off" 2>&1 || true)"
contains "$TURBO_OUT" "Turbo-Status: on" \
  && pass "lumaklar-turbo toggle OK" || fail "lumaklar-turbo failed: $TURBO_OUT"
PUR_OFF_OUT="$(su -s /bin/bash familie -c "lumaklar-pur --pur && lumaklar-pur --status" 2>&1 || true)"
PUR_ON_OUT="$(su -s /bin/bash familie -c "lumaklar-pur --komfort && lumaklar-pur --status" 2>&1 || true)"
contains "$PUR_OFF_OUT" "AI_HUB=off" \
  && contains "$PUR_ON_OUT" "AI_HUB=on" \
  && pass "lumaklar-pur opt-in switch (PUR <-> KOMFORT) OK" || fail "lumaklar-pur failed: OFF=$PUR_OFF_OUT ON=$PUR_ON_OUT"

# v0.5 Functional Test 7: Zeitmaschine status & KI-Zentrale workspace setup
ROLLBACK_OUT="$(lumaklar-rollback-gui --status 2>&1 || true)"
contains "$ROLLBACK_OUT" "LumaKlar Zeitmaschine" \
  && pass "lumaklar-rollback-gui --status OK" || fail "lumaklar-rollback-gui failed: $ROLLBACK_OUT"
AI_STATUS_OUT="$(su -s /bin/bash familie -c "lumaklar-ai --setup-workspace && lumaklar-ai --status" 2>&1 || true)"
contains "$AI_STATUS_OUT" "LumaKlar KI-Zentrale" \
  && [[ -d /home/familie/KI-Projekte && -f /home/familie/.config/lumaklar/ai.conf ]] \
  && pass "lumaklar-ai workspace & profile recommendation OK" || fail "lumaklar-ai failed: $AI_STATUS_OUT"

# v0.5 Functional Test 8: KI-Agenten-Sandbox (can write ONLY in /workspace, blocks ~/Dokumente & ~/.ssh)
AI_PROJ="/tmp/lumaklar-ai-proj-test"
rm -rf "$AI_PROJ"
mkdir -p "$AI_PROJ" /home/familie/Dokumente /home/familie/.ssh
echo "GEHEIM_AI" > /home/familie/Dokumente/steuer.txt
echo "KEY_AI" > /home/familie/.ssh/id_rsa
chown -R familie:familie "$AI_PROJ" /home/familie
AI_SB_OUT="$(su -s /bin/bash familie -c "lumaklar-ai-sandbox '$AI_PROJ' /usr/bin/bash -c '[[ -f \"\$HOME/Dokumente/steuer.txt\" || -f \"\$HOME/.ssh/id_rsa\" ]] && echo AI_LEAK && exit 2; echo AI_WORK_OK > /workspace/agent_out.txt; echo AI_SANDBOX_OK'" 2>&1 || true)"
rm -f /home/familie/Dokumente/steuer.txt /home/familie/.ssh/id_rsa
AI_LEFTOVERS="$( (find /tmp -maxdepth 1 -name 'lumaklar-ai-agent.*' 2>/dev/null; [[ -d /home/familie/.cache ]] && find /home/familie/.cache -maxdepth 1 -name 'lumaklar-ai-agent.*' 2>/dev/null || true) | wc -l )"
if contains "$AI_SB_OUT" "AI_SANDBOX_OK" && grep -q "AI_WORK_OK" "$AI_PROJ/agent_out.txt" && [[ "$AI_LEFTOVERS" -eq 0 ]]; then
  pass "lumaklar-ai-sandbox allowed /workspace write, blocked private files & cleaned up"
else
  fail "lumaklar-ai-sandbox failed: $AI_SB_OUT (leftovers=$AI_LEFTOVERS)"
fi
rm -rf "$AI_PROJ"

echo "SUMMARY: PASS=$PASS FAIL=$FAIL"
[[ "$FAIL" -eq 0 ]]
