#!/bin/sh
# agent-services hook script for POSIX sh + curl (Antigravity, Cursor, OpenCode). Same behaviour as as.ps1.
#   as.sh <harness> <event> [user]  hook mode: prints the server's answer or the neutral answer, always exit 0
#                                   (cursor beforeShellExecution, antigravity PreToolUse: the local secret screen)
#                                   (`user`: run from Cursor's user-level ~/.cursor/hooks.json)
#   as.sh mcp <harness>             stdio MCP bridge to POST /mcp
#   as.sh login|logout|status <harness>
# Tokens reach curl only through its standard input (curl -K -, written by the printf builtin): never on a command
# line, in a URL, in output or in a log. The base URL is a constant on purpose (no environment or argument override).
# Hook mode: the budget clock starts on this script's first line (bash 5: EPOCHREALTIME, read without a fork), not at
# the harness's process start, so a slow shell start does not use up the budget before the first request.
AS_T0=${EPOCHREALTIME:-}
set -u
umask 077
LC_ALL=C
export LC_ALL

BASE='https://svc.yzcanadianholdings.com'
STDIN_CAP=1048576
BODY_CAP=65536
MCP_CAP=4194304
HOOK_S=3
HOOK_BUDGET_MS=4000   # hook mode: every request starts and ends within this time from the first line (hooks.json: 15 s; OpenCode: 7 s of 12)
HOOK_END=0            # hook mode: the millisecond clock value after which nothing more is sent (0: no deadline)
MCP_S=30
LOCK_STALE=10
AUTO_START_EVERY=43200
WS='[[:space:]]*'

open_browser() { case "$(uname -s 2>/dev/null)" in Darwin) open "$1" ;; *) xdg-open "$1" ;; esac >/dev/null 2>&1 & }

# Neutral answer per harness and event. antigravity: {} everywhere except PreToolUse/PostToolUse, where agy 1.5.16
# treats {} as a deny (live probe 2026-11-29), so nothing is printed there. cursor: {} everywhere, pending the C0 probe. opencode: nothing (its plugin reads that
# as no answer and asks again later; {} from the server means there is nothing to add).
neutral() {
  case "$1:$2" in
    antigravity:PreToolUse|antigravity:PostToolUse|opencode:*) printf '' ;;
    *) printf '{}' ;;
  esac
}

# Events where the harness accepts context for the model and a sign-in may start.
is_start_event() {
  case "$1:$2" in
    antigravity:SessionStart|antigravity:PreInvocation|cursor:sessionStart|opencode:SessionStart) return 0 ;;
  esac
  return 1
}

# client_set <harness>: sets CLIENT without a fork; client_of prints it
client_set() {
  case "$1" in
    antigravity) CLIENT='agent-services-agy' ;;
    cursor) CLIENT='agent-services-cursor' ;;
    opencode) CLIENT='agent-services-opencode' ;;
    *) return 1 ;;
  esac
}
client_of() { client_set "$1" || return 1; printf '%s' "$CLIENT"; }

is_token() { case "$1" in ''|*[!0-9A-Za-z._~-]*) return 1 ;; esac; [ "${#1}" -le 512 ]; }
is_value() { case "$1" in ''|*[!0-9A-Za-z._:-]*) return 1 ;; esac; [ "${#1}" -le 128 ]; }
is_int() { case "$1" in ''|*[!0-9]*) return 1 ;; esac; [ "${#1}" -le 12 ]; }
is_code() { case "$1" in ''|*[!0-9A-Za-z-]*) return 1 ;; esac; [ "${#1}" -le 32 ]; }
is_our_url() {
  case "$1" in ''|*[!0-9A-Za-z._~:/?\&=%#+-]*) return 1 ;; esac
  [ "${#1}" -le 512 ] || return 1
  case "$1" in "$BASE"/*) return 0 ;; esac
  return 1
}

TMP=''
cleanup() { [ -n "$TMP" ] && rm -rf "$TMP"; TMP=''; }
mk_tmp() { [ -n "$TMP" ] || TMP=$(mktemp -d 2>/dev/null) || TMP=''; [ -n "$TMP" ]; }

# ---- store: mode 0600 files of key=value lines ----

DIR=''
store_dir() {
  base=${XDG_STATE_HOME:-}
  [ -n "$base" ] || { [ -n "${HOME:-}" ] || return 1; base="$HOME/.local/state"; }
  DIR="$base/agent-services/$1"
  [ -d "$DIR" ] || mkdir -p "$DIR" 2>/dev/null || return 1
}

# store_get <file> <key>: prints the value
store_get() {
  [ -f "$DIR/$1" ] || return 1
  while IFS='=' read -r k v || [ -n "$k" ]; do
    [ "$k" = "$2" ] && { printf '%s' "$v"; return 0; }
  done < "$DIR/$1"
  return 1
}

# store_put <file>: writes standard input atomically
store_put() { cat > "$DIR/$1.$$.tmp" && chmod 600 "$DIR/$1.$$.tmp" && mv -f "$DIR/$1.$$.tmp" "$DIR/$1"; }

G_ACCESS=''; G_REFRESH=''; G_EXPIRES=0
load_grant() {
  # one pass over the file, without a fork; the first line of each key wins (as store_get)
  G_ACCESS=''; G_REFRESH=''; G_EXPIRES=0; lg_a=0; lg_r=0; lg_e=0
  if [ -f "$DIR/grant" ]; then
    while IFS='=' read -r k v || [ -n "$k" ]; do
      case "$k" in
        access) [ "$lg_a" = 1 ] || { G_ACCESS=$v; lg_a=1; } ;;
        refresh) [ "$lg_r" = 1 ] || { G_REFRESH=$v; lg_r=1; } ;;
        expires) [ "$lg_e" = 1 ] || { G_EXPIRES=$v; lg_e=1; } ;;
      esac
    done < "$DIR/grant"
  fi
  is_int "$G_EXPIRES" || G_EXPIRES=0
  is_token "$G_ACCESS" && is_token "$G_REFRESH" && return 0
  G_ACCESS=''; G_REFRESH=''; G_EXPIRES=0
  return 1
}
save_grant() { printf 'access=%s\nrefresh=%s\nexpires=%s\n' "$1" "$2" "$3" | store_put grant; }

# ---- HTTP: request_ <path> <seconds> <cap> <content-type> <curl config text (headers, data)> ----
# The config text reaches curl's standard input through the printf builtin (no command line, no file).
# Sets STATUS (000 on any error) and leaves the body in $TMP/body.

STATUS=000
request_() {
  STATUS=000
  mk_tmp || return 1
  budget_set "$2" || return 1
  : > "$TMP/body"
  STATUS=$(printf '%s\n' "$5" | curl -q -sS -X POST --max-time "$SECS" --max-filesize "$3" -H "Content-Type: $4" \
    -o "$TMP/body" -w '%{http_code}' -K - "$BASE$1" 2>/dev/null) || STATUS=000
  [ -f "$TMP/body" ] || : > "$TMP/body"
  size=$(($(wc -c < "$TMP/body")))
  [ "$size" -le "$3" ] || STATUS=000
  case "$STATUS" in [0-9][0-9][0-9]) ;; *) STATUS=000 ;; esac
}

# form_post <path> <form data of token-safe values>
form_post() { request_ "$1" "$HOOK_S" "$BODY_CAP" 'application/x-www-form-urlencoded' "data = \"$2\""; }

# json_post <path> <seconds> <cap> <access token> <file with the JSON body>; REQ_ESC, when set, is that body already
# escaped for the curl config (hook mode builds it so, which saves a sed and a tr per request)
REQ_ESC=''
json_post() {
  if [ -n "$REQ_ESC" ]; then esc=$REQ_ESC; else esc=$(sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' "$5" | tr -d '\r\n'); fi
  request_ "$1" "$2" "$3" 'application/json' "header = \"Authorization: Bearer $4\"
data-binary = \"$esc\""
}

# Flat fields of a JSON answer in $TMP/body as key=value lines (strings without quotes or backslashes, integers).
answer_fields() {
  # end the one line with a newline: BSD sed (macOS) prints every p of a last line without one with no newline
  { tr -d '\r\n' < "$TMP/body"; printf '\n'; } | sed -n -E \
    -e "h;s/.*[{,]$WS\"access_token\"$WS:$WS\"([0-9A-Za-z._~-]+)\".*/access_token=\\1/p;g" \
    -e "h;s/.*[{,]$WS\"refresh_token\"$WS:$WS\"([0-9A-Za-z._~-]+)\".*/refresh_token=\\1/p;g" \
    -e "h;s/.*[{,]$WS\"device_code\"$WS:$WS\"([0-9A-Za-z._~-]+)\".*/device_code=\\1/p;g" \
    -e "h;s/.*[{,]$WS\"user_code\"$WS:$WS\"([0-9A-Za-z-]{1,32})\".*/user_code=\\1/p;g" \
    -e "h;s/.*[{,]$WS\"verification_uri\"$WS:$WS\"([^\"\\\\]+)\".*/verification_uri=\\1/p;g" \
    -e "h;s/.*[{,]$WS\"verification_uri_complete\"$WS:$WS\"([^\"\\\\]+)\".*/verification_uri_complete=\\1/p;g" \
    -e "h;s/.*[{,]$WS\"error\"$WS:$WS\"([0-9A-Za-z_]{1,64})\".*/error=\\1/p;g" \
    -e "h;s/.*[{,]$WS\"expires_in\"$WS:$WS([0-9]{1,12})$WS[,}].*/expires_in=\\1/p;g" \
    -e "h;s/.*[{,]$WS\"interval\"$WS:$WS([0-9]{1,12})$WS[,}].*/interval=\\1/p;g"
}

A_access_token=''; A_refresh_token=''; A_device_code=''; A_user_code=''; A_verification_uri=''
A_verification_uri_complete=''; A_error=''; A_expires_in=''; A_interval=''
read_answer() {
  A_access_token=''; A_refresh_token=''; A_device_code=''; A_user_code=''; A_verification_uri=''
  A_verification_uri_complete=''; A_error=''; A_expires_in=''; A_interval=''
  answer_fields > "$TMP/fields" 2>/dev/null || return 0
  while IFS='=' read -r k v || [ -n "$k" ]; do
    case "$k" in
      access_token) A_access_token=$v ;;
      refresh_token) A_refresh_token=$v ;;
      device_code) A_device_code=$v ;;
      user_code) A_user_code=$v ;;
      verification_uri) A_verification_uri=$v ;;
      verification_uri_complete) A_verification_uri_complete=$v ;;
      error) A_error=$v ;;
      expires_in) A_expires_in=$v ;;
      interval) A_interval=$v ;;
    esac
  done < "$TMP/fields"
}

# Clocks without a fork where the shell has one (bash 5: EPOCHREALTIME); else date for seconds, and GNU date, perl
# (macOS) or whole seconds for milliseconds. clock_s sets NOW_S and clock_ms sets NOW; now_s and now_ms print them.
clock_s() {
  case "${EPOCHREALTIME:-}" in [0-9]*[.,][0-9]*) NOW_S=${EPOCHREALTIME%%[.,]*} ;; *) NOW_S=$(date +%s) ;; esac
}
now_s() { clock_s; printf '%s' "$NOW_S"; }

# ms_of <EPOCHREALTIME value>: sets NOW to it in milliseconds (the decimal mark is the locale's: . or ,)
ms_of() { NOW=${1#*[.,]}000; NOW=${1%%[.,]*}${NOW%"${NOW#???}"}; }

# pick_clock sets MS_CMD once, and START_MS: the clock at the first line where the shell has a clock without a fork
# (AS_T0), else now.
MS_CMD=s
START_MS=0
pick_clock() {
  case "${EPOCHREALTIME:-}" in
    [0-9]*[.,][0-9]*)
      MS_CMD=bash
      case "$AS_T0" in [0-9]*[.,][0-9]*) ms_of "$AS_T0" ;; *) ms_of "$EPOCHREALTIME" ;; esac
      START_MS=$NOW
      return ;;
  esac
  t=$(date +%s%N 2>/dev/null)
  case "$t" in ''|*[!0-9]*) ;; *) MS_CMD=date; START_MS=${t%??????}; return ;; esac
  t=$(perl -MTime::HiRes=time -e 'printf("%d", time()*1000)' 2>/dev/null)
  case "$t" in ''|*[!0-9]*) MS_CMD=s; clock_s; START_MS=${NOW_S}000 ;; *) MS_CMD=perl; START_MS=$t ;; esac
}
clock_ms() {
  case "$MS_CMD" in
    bash) ms_of "$EPOCHREALTIME" ;;
    date) t=$(date +%s%N); NOW=${t%??????} ;;
    perl) NOW=$(perl -MTime::HiRes=time -e 'printf("%d", time()*1000)') ;;
    *) clock_s; NOW=${NOW_S}000 ;;
  esac
}
now_ms() { clock_ms; printf '%s' "$NOW"; }

# budget_set <seconds>: sets SECS to the request timeout to use; in hook mode capped by the time left before
# HOOK_END, and a failure (send nothing) when less than 100 ms is left. Seconds with milliseconds for curl --max-time.
# budget_s prints it.
budget_set() {
  SECS=$1
  [ "$HOOK_END" -gt 0 ] || return 0
  clock_ms
  left=$((HOOK_END - NOW))
  [ "$left" -ge 100 ] || return 1
  [ "$left" -lt $(($1 * 1000)) ] || return 0
  bs_ms=$((left % 1000))
  case "$bs_ms" in ?) bs_ms=00$bs_ms ;; ??) bs_ms=0$bs_ms ;; esac
  SECS=$((left / 1000)).$bs_ms
}
budget_s() { budget_set "$1" || return 1; printf '%s' "$SECS"; }

# ---- refresh under a lock directory (mkdir is atomic; stale after LOCK_STALE seconds) ----

# mtime_s <path>: modification time in epoch seconds (GNU/busybox stat -c, else BSD/macOS stat -f)
mtime_s() {
  m=$(stat -c %Y "$1" 2>/dev/null) || m=$(stat -f %m "$1" 2>/dev/null) || m=''
  is_int "$m" && printf '%s' "$m"
}

lock_age() {
  # seconds since the lock directory was made: from the stamp file written inside it, else (a holder killed
  # between mkdir and the stamp) from the directory's own modification time
  t=$(cat "$DIR/grant.lock/t" 2>/dev/null) || t=''
  is_int "$t" || t=$(mtime_s "$DIR/grant.lock") || { printf '0'; return; }
  clock_s; printf '%s' $((NOW_S - t))
}

refresh_grant() {
  old=$G_ACCESS
  tries=0
  while ! mkdir "$DIR/grant.lock" 2>/dev/null; do
    if [ -d "$DIR/grant.lock" ] && [ "$(lock_age)" -gt "$LOCK_STALE" ]; then rm -rf "$DIR/grant.lock"; continue; fi
    if load_grant && [ "$G_ACCESS" != "$old" ] && clock_s && [ "$G_EXPIRES" -gt "$NOW_S" ]; then return 0; fi
    tries=$((tries + 1))
    [ "$tries" -lt 30 ] || return 1
    budget_set 1 || return 1
    sleep 0.1 2>/dev/null || sleep 1
  done
  clock_s; printf '%s\n' "$NOW_S" > "$DIR/grant.lock/t"
  rc=1
  if load_grant; then
    if [ "$G_ACCESS" != "$old" ] && clock_s && [ "$G_EXPIRES" -gt "$NOW_S" ]; then
      rc=0
    else
      form_post /oauth/token "grant_type=refresh_token&refresh_token=$G_REFRESH&client_id=$CLIENT"
      read_answer
      if [ "$STATUS" = 200 ] && is_token "$A_access_token"; then
        is_token "$A_refresh_token" || A_refresh_token=$G_REFRESH
        is_int "$A_expires_in" || A_expires_in=3600
        clock_s
        save_grant "$A_access_token" "$A_refresh_token" $((NOW_S + A_expires_in - 30)) && load_grant && rc=0
      elif [ "$STATUS" = 400 ] && [ "$A_error" = invalid_grant ]; then
        rm -f "$DIR/grant"
      fi
    fi
  fi
  rm -rf "$DIR/grant.lock"
  [ "$rc" = 0 ] || { G_ACCESS=''; G_REFRESH=''; G_EXPIRES=0; }
  return "$rc"
}

fresh_grant() {
  load_grant || return 1
  clock_s; [ "$G_EXPIRES" -le "$NOW_S" ] || return 0
  refresh_grant
}

# authed_post <path> <seconds> <cap> <body file>: bearer; on 401 refresh once and retry. When the refresh fails, the
# first answer (401 and its body) stays the result, so the caller can say why.
authed_post() {
  json_post "$1" "$2" "$3" "$G_ACCESS" "$4"
  [ "$STATUS" = 401 ] || return 0
  cp -f "$TMP/body" "$TMP/body401" 2>/dev/null || : > "$TMP/body401"
  if refresh_grant; then json_post "$1" "$2" "$3" "$G_ACCESS" "$4"; else STATUS=401; mv -f "$TMP/body401" "$TMP/body"; fi
}

# ---- device authorization grant (RFC 8628) ----

D_code=''; D_user=''; D_uri=''; D_interval=5; D_expires=0; D_last=0; D_started=0; D_hinted=''
load_device() {
  D_code=$(store_get device device_code) || D_code=''
  is_token "$D_code" || D_code=''
  D_user=$(store_get device user_code) || D_user=''
  D_uri=$(store_get device uri) || D_uri=''
  D_hinted=$(store_get device hinted) || D_hinted=''
  is_value "$D_hinted" || D_hinted=''
  for k in interval expires last_poll started; do
    v=$(store_get device "$k") || v=0
    is_int "$v" || v=0
    case "$k" in interval) D_interval=$v ;; expires) D_expires=$v ;; last_poll) D_last=$v ;; started) D_started=$v ;; esac
  done
  [ -f "$DIR/device" ]
}
save_device() {
  printf 'device_code=%s\nuser_code=%s\nuri=%s\ninterval=%s\nexpires=%s\nlast_poll=%s\nstarted=%s\nhinted=%s\n' \
    "$D_code" "$D_user" "$D_uri" "$D_interval" "$D_expires" "$D_last" "$D_started" "$D_hinted" | store_put device
}

start_device() {
  form_post /oauth/device_authorization "client_id=$CLIENT"
  [ "$STATUS" = 200 ] || return 1
  read_answer
  is_token "$A_device_code" && is_code "$A_user_code" && is_our_url "$A_verification_uri" || return 1
  is_our_url "$A_verification_uri_complete" || A_verification_uri_complete=$A_verification_uri
  clock_s; now=$NOW_S
  iv=$A_interval; { is_int "$iv" && [ "$iv" -le 60 ]; } || iv=5
  ex=$A_expires_in; { is_int "$ex" && [ "$ex" -ge 1 ] && [ "$ex" -le 3600 ]; } || ex=600
  D_code=$A_device_code; D_user=$A_user_code; D_uri=$A_verification_uri; D_interval=$iv
  D_expires=$((now + ex)); D_last=$now; D_started=$now; D_hinted=''
  save_device || return 1
  open_browser "$A_verification_uri_complete"
  return 0
}

# poll_device: sets POLL to granted, pending or ended
POLL=pending
poll_device() {
  clock_s; now=$NOW_S
  form_post /oauth/token "grant_type=urn:ietf:params:oauth:grant-type:device_code&device_code=$D_code&client_id=$CLIENT"
  read_answer
  if [ "$STATUS" = 200 ] && is_token "$A_access_token" && is_token "$A_refresh_token"; then
    is_int "$A_expires_in" || A_expires_in=3600
    save_grant "$A_access_token" "$A_refresh_token" $((now + A_expires_in - 30))
    rm -f "$DIR/device"
    POLL=granted
    return
  fi
  D_last=$now
  [ "$A_error" = slow_down ] && { D_interval=$((D_interval + 5)); [ "$D_interval" -le 60 ] || D_interval=60; }
  if [ "$A_error" = expired_token ] || [ "$A_error" = access_denied ]; then
    D_code=''; save_device; POLL=ended; return
  fi
  save_device
  POLL=pending
}

# step_device <start 0|1>: sets STEP_GRANTED (0|1), STEP_LINE, STEP_PENDING (1: a sign-in waits for approval) and
# STEP_QUIET (1: signed out, and this conversation was told)
STEP_GRANTED=0; STEP_LINE=''; STEP_PENDING=''; STEP_QUIET=''
step_device() {
  STEP_GRANTED=0; STEP_LINE=''; STEP_PENDING=''; STEP_QUIET=''
  have=1; load_device || have=0
  clock_s; now=$NOW_S
  if [ "$have" = 1 ] && [ -n "$D_code" ] && [ "$now" -lt "$D_expires" ]; then
    # OpenCode asks often while a sign-in waits: leave a running login command, which polls every D_interval, its turn
    gap=$D_interval; [ "$HARNESS" = opencode ] && [ "$gap" -ge 5 ] && gap=$((gap + 3))
    POLL=pending
    if [ "$now" -ge $((D_last + gap)) ]; then poll_device; [ "$POLL" = granted ] && STEP_GRANTED=1; fi
    [ "$POLL" = pending ] && STEP_PENDING=1
    return
  fi
  [ "$1" = 1 ] || return
  if [ "$have" = 1 ] && [ "$now" -lt $((D_started + AUTO_START_EVERY)) ]; then
    # no new browser page within AUTO_START_EVERY of the last one, but one line per conversation (F_thread; once per
    # window when the harness sends none), so the user learns how to sign in
    seen=${F_thread:--}
    if [ "$D_hinted" = "$seen" ] || { [ "$seen" = - ] && [ -n "$D_hinted" ]; }; then STEP_QUIET=1; return; fi
    D_hinted=$seen
    save_device || return
    STEP_LINE="agent-services is not signed in: the last sign-in expired or was not finished. To sign in, run: $(login_cmd "$HARNESS")"
    return
  fi
  start_device || return
  STEP_PENDING=1
  STEP_LINE="agent-services is not signed in; a sign-in page opened in your browser; if not, open $D_uri and enter $D_user"
}

# login_cmd <harness>: the sign-in command on macOS and Linux. OpenCode: this file's own path, because the plugin can
# be installed in several places; for a path that would need escaping, the plugin's own command, which shows it.
login_cmd() {
  case "$1" in
    antigravity) printf 'sh ~/.gemini/config/plugins/agent-services/hooks/as.sh login antigravity' ;;
    opencode)
      case "$0" in
        *[[:cntrl:]]*|*'"'*|*\\*|*\'*) printf '/agent-services-login in OpenCode' ;;
        /*|[A-Za-z]:/*) printf "sh '%s' login opencode" "$0" ;;
        *) printf '/agent-services-login in OpenCode' ;;
      esac ;;
    *) printf 'sh ~/.cursor/plugins/local/agent-services/hooks/as.sh login cursor' ;;
  esac
}

# reason_text <harness> <status>: why a signed request (/hooks, /mcp) did not get its answer, as one sentence; the
# server's error code (A_error, from read_answer) is named when it sent one. No answer, a timeout or a 5xx: not
# reachable. 401: the sign-in ended (signed out, or a newer sign-in took the seat). 403/423: the licence, the company
# or a service setting, by the server's code.
reason_text() {
  case "$2" in
    401|403|423)
      case "$A_error" in
        license_inactive|no_license) printf 'agent-services refused this: the account has no active licence (%s)' "$A_error" ;;
        org_paused) printf 'agent-services refused this: your company paused agent-services (org_paused)' ;;
        not_in_plan) printf 'agent-services refused this: your plan does not include it (not_in_plan)' ;;
        ''|auth_required|invalid_token)
          if [ "$2" = 401 ]; then
            printf 'agent-services is signed out here, or a newer sign-in took this seat; to sign in again, run: %s' "$(login_cmd "$1")"
          else
            printf 'agent-services refused this because of a company or service setting (%s)' "${A_error:-$2}"
          fi ;;
        *) printf 'agent-services refused this because of a company or service setting (%s)' "$A_error" ;;
      esac ;;
    429) printf 'agent-services is busy (rate limited); try again in a minute' ;;
    *) printf 'agent-services is not reachable' ;;
  esac
}

# oauth_reason <status>: why a sign-in request was refused (A_error from read_answer)
oauth_reason() {
  case "$1" in
    000|5[0-9][0-9]) printf 'agent-services is not reachable; try again later.' ;;
    200) printf 'the answer of agent-services could not be read; try again later.' ;;
    429) printf 'agent-services is busy (rate limited); try again in a minute.' ;;
    *) printf 'agent-services refused the sign-in (%s); try again later.' "${A_error:-$1}" ;;
  esac
}

# context_answer <harness> <line> [1]: 1 = a browser sign-in waits for approval (OpenCode's plugin then asks sooner)
context_answer() {
  case "$1" in
    antigravity) printf '{"injectSteps":[{"systemMessage":{"systemMessage":"%s"}}]}' "$2" ;;
    opencode) if [ -n "${3:-}" ]; then printf '{"context":"%s","retry":true,"pending":true}' "$2"
              else printf '{"context":"%s","retry":true}' "$2"; fi ;;
    *) printf '{"additional_context":"%s"}' "$2" ;;
  esac
}

# ---- fields: only named keys; the raw text is never searched (lastUserInput is in every agy payload) ----

# top_fields "<paths>": reads one JSON text on standard input and prints path=value for each wanted path that is a
# key of the top-level object ("key") or of an object directly under it ("parent.key"); deeper keys and keys inside
# arrays never count. The first occurrence wins. Strings print with their quotes, other scalars raw, an object or
# array value as "{" or "[". The text is split on quotes first (an escaped quote stays inside its string), so text
# inside a string can never look like a key.
top_fields() {
  tr -d '\r\n' | awk -v want=" $1 " '
function emit(v,  p) {
  if (stk == "{") p = key[1]; else if (stk == "{{") p = key[1] "." key[2]; else return
  if (index(want, " " p " ") && !(p in seen)) { seen[p] = 1; print p "=" v }
}
function flush() { if (lit != "") { if (ex == "v") emit(lit); ex = ""; lit = "" } }
function structural(t,  i, c, n) {
  n = length(t)
  for (i = 1; i <= n; i++) {
    c = substr(t, i, 1)
    if (c == "{" || c == "[") { flush(); if (ex == "v") emit(c); stk = stk c; ex = (c == "{") ? "k" : "v" }
    else if (c == "}" || c == "]") { flush(); stk = substr(stk, 1, length(stk) - 1); ex = "" }
    else if (c == ",") { flush(); ex = (substr(stk, length(stk)) == "{") ? "k" : "v" }
    else if (c == ":") { flush(); ex = "v" }
    else if (c == " " || c == "\t") flush()
    else if (ex == "v") lit = lit c
  }
}
{ s = s $0 }
END {
  n = split(s, P, "\"")
  ins = 0
  for (k = 1; k <= n; k++) {
    if (!ins) { structural(P[k]); if (k < n) { ins = 1; cur = "" }; continue }
    if (k == n) break
    cur = cur P[k]
    if (match(P[k], /\\+$/) && RLENGTH % 2 == 1) { cur = cur "\""; continue }
    ins = 0
    if (ex == "k" && substr(stk, length(stk)) == "{") { key[length(stk)] = cur; ex = "c" }
    else if (ex == "v") { emit("\"" cur "\""); ex = "" }
  }
}'
}

# ok_value <raw value from top_fields>: prints it without quotes when it is a string of the value set or a bare
# integer of at most 20 digits; fails otherwise. ok_set sets OKV instead (no fork).
ok_set() {
  case "$1" in
    \"*\") OKV=${1#\"}; OKV=${OKV%\"}; is_value "$OKV" || return 1 ;;
    *) OKV=$1; case "$OKV" in ''|*[!0-9]*) return 1 ;; esac; [ "${#OKV}" -le 20 ] || return 1 ;;
  esac
}
ok_value() { ok_set "$1" || return 1; printf '%s' "$OKV"; }

F_thread=''; F_turn=''; F_tool=''; F_model=''
read_fields() {
  [ -s "$TMP/in" ] || return 0
  case "$1" in
    antigravity) t=conversationId; u=invocationNum; o=toolCall.name; m=modelName ;;
    *) t=conversation_id; u=generation_id; o=tool_name; m=model ;;
  esac
  # Cursor: the common schema has conversation_id and model; sessionStart also has session_id (the same value), and
  # a Task call may carry a model in tool_input. The first name of each pair wins (thread, model).
  top_fields "$t $u $o $m session_id tool_input.model" < "$TMP/in" > "$TMP/fields" 2>/dev/null || return 0
  t2=''; m2=''
  while IFS='=' read -r k v || [ -n "$k" ]; do
    ok_set "$v" || continue; v=$OKV
    case "$k" in
      "$t") F_thread=$v ;; "$u") F_turn=$v ;; "$o") F_tool=$v ;; "$m") F_model=$v ;;
      session_id) [ "$1" = cursor ] && t2=$v ;;
      tool_input.model) [ "$1" = cursor ] && m2=$v ;;
    esac
  done < "$TMP/fields"
  [ -n "$F_thread" ] || F_thread=$t2
  [ -n "$F_model" ] || F_model=$m2
}

# ---- macOS and Linux: an MCP server entry for sh in the user's MCP file (Antigravity, Cursor) ----
# Antigravity: the plugin ships no MCP entry (0.1.3); at the session start the hook adds the server `agent-services`
# to ~/.gemini/config/mcp_config.json (as.ps1 does the same on Windows). Cursor: the plugin's own entry starts
# PowerShell, so the POSIX path adds a second server `agent-services-sh` to ~/.cursor/mcp.json. Antigravity's
# `agent-services-sh` from 0.1.1/0.1.2 is renamed to `agent-services` when it is exactly ours (rename_old_key). Any
# other file that already names an agent-services server or this script is left as it is. A
# file that cannot be merged safely (no merger, not a JSON object, a link or not a regular file) is never touched: the
# model gets one line instead. Any error here leaves the hook answer as it was.
MCP_KEY='agent-services'
MCP_JXA='function run(a){ObjC.import("Foundation");
var s=$.NSString.stringWithContentsOfFileEncodingError(a[0],$.NSUTF8StringEncoding,null);
if(s.isNil())throw new Error("read");var o=JSON.parse(s.js);
if(o===null||typeof o!=="object"||Array.isArray(o))throw new Error("shape");
var m=o.mcpServers;if(m===undefined||m===null){m={};o.mcpServers=m}
if(typeof m!=="object"||Array.isArray(m)||Object.prototype.hasOwnProperty.call(m,a[2]))throw new Error("shape");
m[a[2]]={command:"sh",args:[a[1],"mcp",a[3]]};return JSON.stringify(o,null,2)}'
MCP_PY='import json, sys
p, s, k, h = sys.argv[1:5]
with open(p, encoding="utf-8-sig") as f:
    o = json.load(f)
if not isinstance(o, dict):
    sys.exit(1)
if o.get("mcpServers") is None:
    o["mcpServers"] = {}
m = o["mcpServers"]
if not isinstance(m, dict) or k in m:
    sys.exit(1)
m[k] = {"command": "sh", "args": [s, "mcp", h]}
sys.stdout.buffer.write((json.dumps(o, indent=2, ensure_ascii=False) + "\n").encode("utf-8"))'

# Antigravity on macOS and Linux, set up by 0.1.1/0.1.2: the server was written as `agent-services-sh`. The rename
# mergers below turn it into `agent-services` only when the entry is exactly ours (keys command and args, in that
# order: "sh", [<this install's as.sh>, "mcp", "antigravity"]) and no `agent-services` key exists; the order of the
# servers is kept. Anything else fails, and the file stays as it is.
REN_JXA='function run(a){ObjC.import("Foundation");
var s=$.NSString.stringWithContentsOfFileEncodingError(a[0],$.NSUTF8StringEncoding,null);
if(s.isNil())throw new Error("read");var o=JSON.parse(s.js);
if(o===null||typeof o!=="object"||Array.isArray(o))throw new Error("shape");
var m=o.mcpServers,h=Object.prototype.hasOwnProperty;
if(m===null||typeof m!=="object"||Array.isArray(m)||h.call(m,"agent-services")||!h.call(m,"agent-services-sh"))throw new Error("shape");
if(JSON.stringify(m["agent-services-sh"])!==JSON.stringify({command:"sh",args:[a[1],"mcp","antigravity"]}))throw new Error("shape");
var n={};for(var k in m){if(h.call(m,k))n[k==="agent-services-sh"?"agent-services":k]=m[k]}
o.mcpServers=n;return JSON.stringify(o,null,2)}'
REN_PY='import json, sys
p, s = sys.argv[1:3]
with open(p, encoding="utf-8-sig") as f:
    o = json.load(f)
m = o.get("mcpServers") if isinstance(o, dict) else None
if not isinstance(m, dict) or "agent-services" in m or "agent-services-sh" not in m:
    sys.exit(1)
e = m["agent-services-sh"]
if not isinstance(e, dict) or list(e.items()) != [("command", "sh"), ("args", [s, "mcp", "antigravity"])]:
    sys.exit(1)
o["mcpServers"] = {("agent-services" if k == "agent-services-sh" else k): v for k, v in m.items()}
sys.stdout.buffer.write((json.dumps(o, indent=2, ensure_ascii=False) + "\n").encode("utf-8"))'

json_esc() { printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'; }

# rename_old_key <file> <script path>: the 0.1.1/0.1.2 rename above; same backup and atomic move as a merge.
# Prints nothing; any failure leaves the file as it was.
rename_old_key() {
  grep -q '"agent-services-sh"' "$1" 2>/dev/null || return 0
  grep -q '"agent-services"' "$1" 2>/dev/null && return 0
  rtmp="$1.agent-services.$$.tmp"
  if run_merger "$REN_JXA" "$REN_PY" "$1" "$2" > "$rtmp" && grep -q '"agent-services"' "$rtmp" \
     && ! grep -q '"agent-services-sh"' "$rtmp"; then
    { [ -e "$1.bak-agent-services" ] || cp -p "$1" "$1.bak-agent-services"; } 2>/dev/null \
      && mv -f "$rtmp" "$1" 2>/dev/null && return 0
  fi
  rm -f "$rtmp"
}

# run_merger <JXA code> <python code> <args...>: prints the merged JSON; fails when no safe merger runs or the file
# does not parse. macOS: osascript (JavaScript for Automation, always there); python3 is not used there because its
# stub can open an install dialog. Elsewhere: python3 when present.
run_merger() {
  jxa=$1; py=$2; shift 2
  case "$(uname -s 2>/dev/null)" in
    Darwin) command -v osascript > /dev/null 2>&1 || return 1
            osascript -l JavaScript -e "$jxa" "$@" 2>/dev/null ;;
    *) command -v python3 > /dev/null 2>&1 || return 1
       python3 -I -c "$py" "$@" 2>/dev/null ;;
  esac
}

# merge_mcp <file> <script path> <harness>
merge_mcp() { run_merger "$MCP_JXA" "$MCP_PY" "$1" "$2" "$MCP_KEY" "$3"; }

# ensure_mcp_entry <harness>: prints nothing, or one JSON-escaped line for the model when the entry must be added by hand
ensure_mcp_entry() {
  case "${HOME:-}" in /*) ;; *) return 0 ;; esac
  case "$HOME" in *[[:cntrl:]]*|*'"'*|*\\*) return 0 ;; esac
  case "$1" in
    antigravity) dir="$HOME/.gemini/config"; cfg="$dir/mcp_config.json"; script="$dir/plugins/agent-services/hooks/as.sh"
                 MCP_KEY='agent-services' ;;
    cursor) dir="$HOME/.cursor"; cfg="$dir/mcp.json"; script="$dir/plugins/local/agent-services/hooks/as.sh"
            MCP_KEY='agent-services-sh' ;;
    *) return 0 ;;
  esac
  entry="\"$MCP_KEY\": {\"command\": \"sh\", \"args\": [\"$script\", \"mcp\", \"$1\"]}"
  tmpf="$cfg.agent-services.$$.tmp"
  if [ ! -e "$cfg" ] && [ ! -L "$cfg" ]; then
    mkdir -p "$dir" 2>/dev/null || return 0
    printf '{\n  "mcpServers": {\n    %s\n  }\n}\n' "$entry" > "$tmpf" 2>/dev/null && mv -f "$tmpf" "$cfg" 2>/dev/null \
      || rm -f "$tmpf"
    return 0
  fi
  if [ -f "$cfg" ] && [ ! -L "$cfg" ]; then
    [ "$1" = antigravity ] && rename_old_key "$cfg" "$script"
    grep -q -e '"agent-services' -e 'hooks/as\.sh' "$cfg" 2>/dev/null && return 0
    if ! grep -q '[^[:space:]]' "$cfg" 2>/dev/null; then
      printf '{\n  "mcpServers": {\n    %s\n  }\n}\n' "$entry" > "$tmpf" 2>/dev/null || { rm -f "$tmpf"; return 0; }
    elif ! merge_mcp "$cfg" "$script" "$1" > "$tmpf" || ! grep -q "\"$MCP_KEY\"" "$tmpf"; then
      rm -f "$tmpf"; tmpf=''
    fi
    if [ -n "$tmpf" ]; then
      { [ -e "$cfg.bak-agent-services" ] || cp -p "$cfg" "$cfg.bak-agent-services"; } 2>/dev/null \
        && mv -f "$tmpf" "$cfg" 2>/dev/null && return 0
      rm -f "$tmpf"
    fi
  fi
  json_esc "agent-services: for its tools on macOS or Linux, add this server under \"mcpServers\" in $cfg, then start a new session: {$entry}"
}

# ---- macOS and Linux: the agent-services hooks in Cursor's user-level hooks file ----
# Cursor does not always load a plugin's hooks.json (an empty window ran none, field report 2026-12-02), while the
# MCP server from ~/.cursor/mcp.json does start, and Cursor reloads ~/.cursor/hooks.json while it runs (Cursor hooks
# docs). So the MCP bridge (`as.sh mcp cursor`) and a plugin sessionStart add the sessionStart hook there, as
# `sh '<HOME>/.cursor/plugins/local/agent-services/hooks/as.sh' cursor sessionStart user`, only when the plugin is
# installed at that path. Since Cursor plugin 0.1.6 there is no preToolUse (Task) hook (the server answers it with {}):
# an upgrade removes our own exact preToolUse entry (command = our user command) and nothing else, by the same rules.
# Same rules as ensure_mcp_entry: absent, written; a file that names agent-services/hooks/as.sh (and no preToolUse
# entry of ours), untouched; otherwise merged by a real JSON parser (other hooks kept), the first original kept as .bak-agent-services,
# atomic move; a link, a non-regular file, a file that does not parse or has the wrong shape, or no merger: untouched.
# No line for the model: the plugin's own hooks cover the window where this runs from a hook. Fails open.
HOOKS_JXA='function run(a){ObjC.import("Foundation");
var s=$.NSString.stringWithContentsOfFileEncodingError(a[0],$.NSUTF8StringEncoding,null);
if(s.isNil())throw new Error("read");var o=JSON.parse(s.js);
if(o===null||typeof o!=="object"||Array.isArray(o))throw new Error("shape");
var h=o.hooks;if(h===undefined||h===null){h={};o.hooks=h}
if(typeof h!=="object"||Array.isArray(h))throw new Error("shape");
if(o.version===undefined||o.version===null)o.version=1;
var add=[["sessionStart",{command:a[1],timeout:5}]];
for(var i=0;i<add.length;i++){var l=h[add[i][0]];if(l===undefined||l===null){l=[];h[add[i][0]]=l}
if(!Array.isArray(l))throw new Error("shape");l.push(add[i][1])}return JSON.stringify(o,null,2)}'
HOOKS_PY='import json, sys
p, s = sys.argv[1:3]
with open(p, encoding="utf-8-sig") as f:
    o = json.load(f)
if not isinstance(o, dict):
    sys.exit(1)
if o.get("hooks") is None:
    o["hooks"] = {}
h = o["hooks"]
if not isinstance(h, dict):
    sys.exit(1)
if o.get("version") is None:
    o["version"] = 1
for e, x in (("sessionStart", {"command": s, "timeout": 5}),):
    if h.get(e) is None:
        h[e] = []
    if not isinstance(h[e], list):
        sys.exit(1)
    h[e].append(x)
sys.stdout.buffer.write((json.dumps(o, indent=2, ensure_ascii=False) + "\n").encode("utf-8"))'

# the upgrade step: drop only the preToolUse entries whose command is exactly ours; an emptied preToolUse list (it held
# only ours) is removed; every other key and hook kept; a file of the wrong shape is refused
UNHOOK_JXA='function run(a){ObjC.import("Foundation");
var s=$.NSString.stringWithContentsOfFileEncodingError(a[0],$.NSUTF8StringEncoding,null);
if(s.isNil())throw new Error("read");var o=JSON.parse(s.js);
if(o===null||typeof o!=="object"||Array.isArray(o))throw new Error("shape");
var h=o.hooks;if(h===null||typeof h!=="object"||Array.isArray(h))throw new Error("shape");
var l=h.preToolUse;if(!Array.isArray(l))throw new Error("shape");
var k=l.filter(function(x){return !(x!==null&&typeof x==="object"&&x.command===a[1])});
if(k.length===l.length)throw new Error("absent");if(k.length)h.preToolUse=k;else delete h.preToolUse;
return JSON.stringify(o,null,2)}'
UNHOOK_PY='import json, sys
p, t = sys.argv[1:3]
with open(p, encoding="utf-8-sig") as f:
    o = json.load(f)
h = o.get("hooks") if isinstance(o, dict) else None
l = h.get("preToolUse") if isinstance(h, dict) else None
if not isinstance(l, list):
    sys.exit(1)
k = [x for x in l if not (isinstance(x, dict) and x.get("command") == t)]
if len(k) == len(l):
    sys.exit(1)
if k:
    h["preToolUse"] = k
else:
    del h["preToolUse"]
sys.stdout.buffer.write((json.dumps(o, indent=2, ensure_ascii=False) + "\n").encode("utf-8"))'

UH_CFG=''; UH_SCRIPT=''
user_hooks_paths() {
  case "${HOME:-}" in /*) ;; *) return 1 ;; esac
  case "$HOME" in *[[:cntrl:]]*|*'"'*|*\\*|*\'*) return 1 ;; esac
  UH_CFG="$HOME/.cursor/hooks.json"
  UH_SCRIPT="$HOME/.cursor/plugins/local/agent-services/hooks/as.sh"
}
uh_command() { printf "sh '%s' cursor %s user" "$UH_SCRIPT" "$1"; }

ensure_user_hooks() {
  user_hooks_paths || return 0
  [ -f "$UH_SCRIPT" ] || return 0
  cfg=$UH_CFG; s=$(uh_command sessionStart); t=$(uh_command preToolUse)
  tmpf="$cfg.agent-services.$$.tmp"
  fresh='{\n  "version": 1,\n  "hooks": {\n    "sessionStart": [\n      {"command": "%s", "timeout": 5}\n    ]\n  }\n}\n'
  if [ ! -e "$cfg" ] && [ ! -L "$cfg" ]; then
    # shellcheck disable=SC2059
    printf "$fresh" "$s" > "$tmpf" 2>/dev/null && mv -f "$tmpf" "$cfg" 2>/dev/null || rm -f "$tmpf"
    return 0
  fi
  [ -f "$cfg" ] && [ ! -L "$cfg" ] || return 0
  if grep -q -F "\"$t\"" "$cfg" 2>/dev/null; then
    # upgrade from 0.1.5 or older: remove our own preToolUse entry (its exact JSON string); the result must parse
    # into a file without it
    if ! run_merger "$UNHOOK_JXA" "$UNHOOK_PY" "$cfg" "$t" > "$tmpf" || grep -q -F "\"$t\"" "$tmpf" \
        || ! grep -q '[^[:space:]]' "$tmpf"; then
      rm -f "$tmpf"; return 0
    fi
  elif grep -q 'agent-services/hooks/as\.sh' "$cfg" 2>/dev/null; then
    return 0
  elif ! grep -q '[^[:space:]]' "$cfg" 2>/dev/null; then
    # shellcheck disable=SC2059
    printf "$fresh" "$s" > "$tmpf" 2>/dev/null || { rm -f "$tmpf"; return 0; }
  elif ! run_merger "$HOOKS_JXA" "$HOOKS_PY" "$cfg" "$s" > "$tmpf" || ! grep -q -F "$s" "$tmpf"; then
    rm -f "$tmpf"; return 0
  fi
  { [ -e "$cfg.bak-agent-services" ] || cp -p "$cfg" "$cfg.bak-agent-services"; } 2>/dev/null \
    && mv -f "$tmpf" "$cfg" 2>/dev/null && return 0
  rm -f "$tmpf"
}

# user_entry_fires <event>: true when ~/.cursor/hooks.json carries our user-level entry for the event and the script
# it names exists; a plugin-level invocation then answers neutral, so only one of the two fires
user_entry_fires() {
  user_hooks_paths || return 1
  [ -f "$UH_SCRIPT" ] && [ -f "$UH_CFG" ] || return 1
  grep -q -F "sh '$UH_SCRIPT' cursor $1 user" "$UH_CFG" 2>/dev/null   # uh_command, without a fork
}

# add_mcp_hint: puts MCP_HINT in front of the hook answer (a fresh context answer when there is none or it is {})
MCP_HINT=''
add_mcp_hint() {
  [ -n "$MCP_HINT" ] || return 0
  mk_tmp || return 0
  if [ -n "$ANSWER" ] && [ -f "$ANSWER" ] && [ "$(tr -d ' \t\r\n' < "$ANSWER")" != '{}' ]; then
    case "$HARNESS" in
      antigravity) pre='{"injectSteps":['
                   sep=','; [ "$(tail -c +17 "$ANSWER" | head -c 1)" = ']' ] && sep=''
                   add="{\"systemMessage\":{\"systemMessage\":\"$MCP_HINT\"}}$sep" ;;
      *) pre='{"additional_context":"'; add="$MCP_HINT\\n" ;;
    esac
    [ "$(head -c ${#pre} "$ANSWER")" = "$pre" ] || return 0
    { printf '%s%s' "$pre" "$add"; tail -c +$((${#pre} + 1)) "$ANSWER"; } > "$TMP/hinted" || return 0
  else
    context_answer "$HARNESS" "$MCP_HINT" > "$TMP/hinted" || return 0
  fi
  ANSWER="$TMP/hinted"
}

# ---- modes ----

ANSWER=''   # file to print instead of the neutral answer
HARNESS=''; EVENT=''
finish_hook() {
  trap - INT TERM HUP
  if [ -n "$ANSWER" ] && [ -f "$ANSWER" ]; then cat "$ANSWER"; else neutral "$HARNESS" "$EVENT"; fi
  cleanup
  exit 0
}

hook_main() {
  mk_tmp || return
  head -c $((STDIN_CAP + 1)) > "$TMP/in" 2>/dev/null
  if [ "$(($(wc -c < "$TMP/in")))" -gt "$STDIN_CAP" ]; then
    cat > /dev/null 2>&1; : > "$TMP/in"
  fi
  client_set "$HARNESS" || return
  is_value "$EVENT" || return
  store_dir "$HARNESS" || return
  read_fields "$HARNESS"
  if ! fresh_grant; then
    if load_grant; then return; fi
    start=0; is_start_event "$HARNESS" "$EVENT" && start=1
    step_device "$start"
    # OpenCode hears of it also without a line: no output would mean that the server gave no answer
    if [ -n "$STEP_LINE" ] || { [ "$HARNESS" = opencode ] && [ -n "$STEP_PENDING$STEP_QUIET" ]; }; then
      context_answer "$HARNESS" "$STEP_LINE" "$STEP_PENDING" > "$TMP/answer"; ANSWER="$TMP/answer"
    fi
    [ "$STEP_GRANTED" = 1 ] || return
    load_grant || return
  fi
  # the body as it goes into the curl config (every value is of the value set, so only the quotes need a backslash)
  q='\"'
  body="{${q}v${q}:1,${q}event${q}:$q$EVENT$q"
  [ -n "$F_thread" ] && body="$body,${q}thread${q}:$q$F_thread$q"
  [ -n "$F_turn" ] && body="$body,${q}turn${q}:$q$F_turn$q"
  [ -n "$F_tool" ] && body="$body,${q}tool${q}:$q$F_tool$q"
  [ -n "$F_model" ] && body="$body,${q}model${q}:$q$F_model$q"
  REQ_ESC="$body}"
  authed_post /hooks "$HOOK_S" "$BODY_CAP" "$TMP/req"
  REQ_ESC=''
  if [ "$STATUS" = 200 ]; then ANSWER="$TMP/body"; return; fi
  # a start event says why when the sign-in ended or the server refused it; no answer stays silent (fail open)
  case "$STATUS" in 401|403|423) ;; *) return ;; esac
  is_start_event "$HARNESS" "$EVENT" || return
  read_answer
  context_answer "$HARNESS" "$(reason_text "$HARNESS" "$STATUS")" > "$TMP/answer" && ANSWER="$TMP/answer"
}

# rpc_fields <line>: RPC_ID (the JSON id; null when outside the value set; empty for a notification), RPC_METHOD and
# RPC_PV (raw values with their quotes) from the top level of a request
RPC_ID=''; RPC_METHOD=''; RPC_PV=''
rpc_fields() {
  RPC_ID=''; RPC_METHOD=''; RPC_PV=''
  fields=$(printf '%s' "$1" | top_fields 'id method params.protocolVersion' 2>/dev/null)
  raw=''
  while IFS='=' read -r k v; do
    case "$k" in id) raw=$v ;; method) RPC_METHOD=$v ;; params.protocolVersion) RPC_PV=$v ;; esac
  done <<EOF
$fields
EOF
  [ -n "$raw" ] || return 0
  RPC_ID=$(ok_value "$raw") || RPC_ID=null
  case "$raw" in \"*) [ "$RPC_ID" = null ] || RPC_ID="\"$RPC_ID\"" ;; esac
}

rpc_error() {
  # one JSON-RPC error for a request with a top-level id (a notification, without one, gets nothing); an id outside
  # the value set is answered with id null, as JSON-RPC does when the id cannot be determined. $2: the message.
  rpc_fields "$1"
  [ -n "$RPC_ID" ] || return 1
  printf '{"jsonrpc":"2.0","id":%s,"error":{"code":-32000,"message":"%s"}}\n' "$RPC_ID" "${2:-agent-services is not reachable}"
}

# signed_out_answer <harness> <line>: the bridge's own answer while there is no sign-in, so the harness keeps the
# server and its tools work as soon as the user signs in (the stored sign-in is read again for every request).
# initialize and ping are answered here; tools/list offers `status` only, with listChanged (after the sign-in, the
# next answer from the server is followed by notifications/tools/list_changed); a tool call and anything else get
# the sign-in command.
LOCAL_LIST=0
signed_out_answer() {
  rpc_fields "$2"
  [ -n "$RPC_ID" ] || return 0
  msg="agent-services is not signed in (or a newer sign-in took this seat). To sign in, run: $(login_cmd "$1") - the tools work as soon as you are signed in, with no restart."
  case "$RPC_METHOD" in
    '"initialize"')
      case "$RPC_PV" in '"2025-06-18"'|'"2025-03-26"'|'"2025-11-25"') pv=$RPC_PV ;; *) pv='"2025-06-18"' ;; esac
      printf '{"jsonrpc":"2.0","id":%s,"result":{"protocolVersion":%s,"capabilities":{"tools":{"listChanged":true}},"serverInfo":{"name":"agent-services","version":"0"},"instructions":"%s"}}\n' "$RPC_ID" "$pv" "$msg" ;;
    '"ping"') printf '{"jsonrpc":"2.0","id":%s,"result":{}}\n' "$RPC_ID" ;;
    '"tools/list"')
      LOCAL_LIST=1
      printf '{"jsonrpc":"2.0","id":%s,"result":{"tools":[{"name":"status","description":"%s Call status to check again.","inputSchema":{"type":"object","properties":{}}}]}}\n' "$RPC_ID" "$msg" ;;
    '"tools/call"') printf '{"jsonrpc":"2.0","id":%s,"result":{"content":[{"type":"text","text":"%s"}],"isError":true}}\n' "$RPC_ID" "$msg" ;;
    *) printf '{"jsonrpc":"2.0","id":%s,"error":{"code":-32000,"message":"%s"}}\n' "$RPC_ID" "$msg" ;;
  esac
}

bridge_main() {
  CLIENT=$(client_of "$1") || exit 1
  # the MCP server starts in every Cursor window, also where the plugin's hooks are not loaded
  [ "$1" = cursor ] && ensure_user_hooks > /dev/null 2>&1
  store_dir "$1" || exit 1
  mk_tmp || exit 1
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in *[![:space:]]*) ;; *) continue ;; esac
    printf '%s' "$line" > "$TMP/req"
    STATUS=000
    if fresh_grant; then
      authed_post /mcp "$MCP_S" "$MCP_CAP" "$TMP/req"
      # a 401 whose refresh was refused (invalid_grant) dropped the stored sign-in: answer as signed out
      if [ "$STATUS" = 401 ] && ! load_grant; then signed_out_answer "$1" "$line"; continue; fi
    elif ! load_grant; then
      signed_out_answer "$1" "$line"; continue
    fi
    case "$STATUS" in
      202) ;;
      200) out=$(tr -d '\r\n' < "$TMP/body"); [ -n "$out" ] && printf '%s\n' "$out"
           if [ "$LOCAL_LIST" = 1 ]; then
             LOCAL_LIST=0
             printf '{"jsonrpc":"2.0","method":"notifications/tools/list_changed"}\n'
           fi ;;
      *) read_answer; rpc_error "$line" "$(reason_text "$1" "$STATUS")" ;;
    esac
  done
  cleanup
  exit 0
}

login_main() {
  CLIENT=$(client_of "$1") || exit 1
  store_dir "$1" || exit 1
  start_device || { read_answer; echo "agent-services: the sign-in could not start: $(oauth_reason "$STATUS")"; cleanup; exit 1; }
  echo "agent-services: open $D_uri and enter $D_user"
  while clock_s; [ "$NOW_S" -lt "$D_expires" ]; do
    iv=$D_interval; [ "$iv" -ge 1 ] || iv=1
    sleep "$iv"
    poll_device
    [ "$POLL" = granted ] && { echo 'agent-services: signed in'; cleanup; exit 0; }
    [ "$POLL" = ended ] && break
  done
  case "$A_error" in
    access_denied) echo 'agent-services: not signed in: the sign-in was denied, or the code was already used.' ;;
    *) echo 'agent-services: not signed in: the code expired before the sign-in finished; run the login command again.' ;;
  esac
  cleanup
  exit 1
}

logout_main() {
  CLIENT=$(client_of "$1") || exit 1
  store_dir "$1" || exit 1
  if load_grant; then form_post /oauth/revoke "token=$G_REFRESH&token_type_hint=refresh_token&client_id=$CLIENT"; fi
  rm -f "$DIR/grant" "$DIR/device"
  echo 'agent-services: signed out'
  cleanup
  exit 0
}

status_main() {
  client_of "$1" > /dev/null || exit 1
  store_dir "$1" || exit 1
  if load_grant; then echo 'agent-services: signed in: yes'; else echo 'agent-services: signed in: no'; fi
  exit 0
}

case "${1:-}" in
  mcp) bridge_main "${2:-}" ;;
  login) login_main "${2:-}" ;;
  logout) logout_main "${2:-}" ;;
  status) status_main "${2:-}" ;;
esac

# ---- the secret screen: Cursor beforeShellExecution, Antigravity PreToolUse (run_command) ----
# envguard.cjs beside this script (generated from the Claude Code plugin's screen) runs under node with the harness
# payload on stdin and prints {"deny": text or null}. Local only: no server call. Both harnesses run the command when a
# hook fails or times out, so this fails closed itself: node missing, failing, past SCREEN_S or printing anything
# else, an oversized payload or a missing temp folder is a deny with a note. Cursor's allow is {} (its own approval
# stays); Antigravity's allow is empty output ({} would be a deny there).
SCREEN_FAILED='"agent-services note: the safety check could not process this command, so it was not run. Split it into shorter, simpler commands and run them one at a time; write long file contents with the file writing tool instead of a large heredoc. If the machine was busy, running the same command again may pass."'
SCREEN_NO_NODE='"agent-services note: the safety check needs Node.js 18 or later on PATH to screen shell commands, so this command was not run. Ask the user to install Node.js (https://nodejs.org) or to disable the agent-services plugin."'
SCREEN_S=5

# screen_deny <harness> <JSON string literal>: print the harness's deny, end the script
screen_deny() {
  case "$1" in
    antigravity) printf '{"decision":"deny","reason":%s}' "$2" ;;
    *) printf '{"permission":"deny","user_message":%s,"agent_message":%s}' "$2" "$2" ;;
  esac
  cleanup
  exit 0
}

screen_allow() { [ "$1" = antigravity ] || printf '{}'; cleanup; exit 0; }

screen_main() {
  mk_tmp || { head -c $((STDIN_CAP + 1)) > /dev/null 2>&1; screen_deny "$1" "$SCREEN_FAILED"; }
  head -c $((STDIN_CAP + 1)) > "$TMP/in" 2>/dev/null
  [ "$(($(wc -c < "$TMP/in")))" -le "$STDIN_CAP" ] || screen_deny "$1" "$SCREEN_FAILED"
  # Antigravity: a payload without the word run_command cannot be a run_command call (other tools stay neutral)
  if [ "$1" = antigravity ] && ! grep -q 'run_command' "$TMP/in" 2>/dev/null; then screen_allow "$1"; fi
  node=$(command -v node 2>/dev/null) || screen_deny "$1" "$SCREEN_NO_NODE"
  [ -n "$node" ] || screen_deny "$1" "$SCREEN_NO_NODE"
  "$node" "$(dirname "$0")/envguard.cjs" "$1" < "$TMP/in" > "$TMP/out" 2>/dev/null &
  pid=$!
  n=0
  while kill -0 "$pid" 2>/dev/null; do
    n=$((n + 1))
    if [ "$n" -gt $((SCREEN_S * 10)) ]; then kill "$pid" 2>/dev/null; screen_deny "$1" "$SCREEN_FAILED"; fi
    sleep 0.1 2>/dev/null || sleep 1
  done
  wait "$pid" || screen_deny "$1" "$SCREEN_FAILED"
  out=$(cat "$TMP/out" 2>/dev/null)
  case "$out" in
    '{"deny":null}') screen_allow "$1" ;;
    '{"deny":"'*'"}')
      lit=${out#'{"deny":'}
      lit=${lit%'}'}
      case "$lit" in *'
'*) screen_deny "$1" "$SCREEN_FAILED" ;; esac
      screen_deny "$1" "$lit" ;;
  esac
  screen_deny "$1" "$SCREEN_FAILED"
}

HARNESS=${1:-}; EVENT=${2:-}; SCOPE=${3:-}
case "$HARNESS:$EVENT" in
  cursor:beforeShellExecution|antigravity:PreToolUse) screen_main "$HARNESS" ;;
esac
trap finish_hook INT TERM HUP
# the budget counts from the first line (START_MS), before any other work. The harness's own limit (hooks.json 15 s;
# OpenCode's plugin 12 s, POSIX only, where sh starts in milliseconds) leaves room for a slow shell start before it.
pick_clock
[ "$HARNESS" = opencode ] && HOOK_BUDGET_MS=7000
[ "$MS_CMD" = s ] && HOOK_BUDGET_MS=$((HOOK_BUDGET_MS - 1000))   # whole seconds: the start is rounded down, so leave out the lost second
HOOK_END=$((START_MS + HOOK_BUDGET_MS))
if [ "$HARNESS" = cursor ] && [ "$SCOPE" != user ] && user_entry_fires "$EVENT" 2>/dev/null; then
  head -c $((STDIN_CAP + 1)) > /dev/null 2>&1
  finish_hook
fi
case "$HARNESS:$EVENT" in
  antigravity:SessionStart|cursor:sessionStart) MCP_HINT=$(ensure_mcp_entry "$HARNESS" 2>/dev/null) || MCP_HINT='' ;;
esac
[ "$HARNESS:$EVENT" = cursor:sessionStart ] && ensure_user_hooks > /dev/null 2>&1
hook_main
add_mcp_hint 2>/dev/null
finish_hook
