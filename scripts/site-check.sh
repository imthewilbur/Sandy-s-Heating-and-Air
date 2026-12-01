#!/usr/bin/env bash
# Live site and redirect check for sandysheatingandair.com.
# Run by .github/workflows/site-check.yml. Prints one "RESULT|status|check|detail"
# line per check (read by the monthly SEO report) and writes a table to the job summary.
# Exits 1 if any check FAILs; WARN (e.g. a temporary 302 instead of a 301) does not fail the run.

set -u
SITE="https://sandysheatingandair.com"
UA="SandysSiteCheck/1.0 (+https://github.com/imthewilbur/Sandy-s-Heating-and-Air)"
FAILS=0
WARNS=0
ROWS=""

record() { # status check detail
  echo "RESULT|$1|$2|$3"
  ROWS+="| $1 | $2 | $3 |"$'\n'
  [ "$1" = "FAIL" ] && FAILS=$((FAILS + 1))
  [ "$1" = "WARN" ] && WARNS=$((WARNS + 1))
}

# A page on the main site must answer 200 over HTTPS with no redirect.
check_page() {
  local path="$1" expect="${2:-200}" out code
  out=$(curl -sS -o /dev/null -A "$UA" --max-time 20 -w '%{http_code}' "$SITE$path" 2>&1)
  code="${out: -3}"
  if [ "$code" = "$expect" ]; then
    record PASS "$SITE$path" "HTTP $code"
  else
    record FAIL "$SITE$path" "expected $expect, got: $out"
  fi
}

# A URL must end up on https://sandysheatingandair.com/ and its first hop must be permanent (301/308).
check_redirect() {
  local url="$1" first final hops out
  out=$(curl -sS -o /dev/null -A "$UA" --max-time 25 -L --max-redirs 6 \
        -w '%{http_code} %{url_effective} %{num_redirects}' "$url" 2>&1)
  if [ $? -ne 0 ]; then
    record FAIL "$url" "request failed: $(echo "$out" | tr '\n' ' ' | cut -c1-150)"
    return
  fi
  read -r finalcode final hops <<<"$out"
  first=$(curl -sS -o /dev/null -A "$UA" --max-time 20 -w '%{http_code}' "$url" 2>/dev/null)
  case "$final" in
    https://sandysheatingandair.com/*) ;;
    *) record FAIL "$url" "ends at $final (HTTP $finalcode), not the new site"; return ;;
  esac
  if [ "$finalcode" != "200" ]; then
    record FAIL "$url" "reaches $final but it answers HTTP $finalcode"
  elif [ "$first" = "301" ] || [ "$first" = "308" ]; then
    record PASS "$url" "$first -> $final ($hops hop(s))"
  else
    record WARN "$url" "redirects with $first (temporary, should be 301) -> $final"
  fi
}

# 1. Main site pages over HTTPS
for p in / /services.html /service-areas.html /financing.html /our-story.html /blog.html \
         /contact.html /thank-you.html /sitemap.xml /robots.txt /llms.txt; do
  check_page "$p"
done
check_page /this-page-should-not-exist-404-check 404

# 2. HTTP -> HTTPS and www on the main domain
check_redirect "http://sandysheatingandair.com/"
check_redirect "https://www.sandysheatingandair.com/"

# 3. Old domains must permanently redirect to the new site
for d in sandyshvacllcomaha.com www.sandyshvacllcomaha.com callsandys.com www.callsandys.com; do
  check_redirect "http://$d/"
  check_redirect "https://$d/"
done

# 4. HTTPS certificate expiry on the main site
exp=$(echo | openssl s_client -servername sandysheatingandair.com -connect sandysheatingandair.com:443 2>/dev/null \
      | openssl x509 -noout -enddate 2>/dev/null | cut -d= -f2)
if [ -n "$exp" ]; then
  days=$(( ($(date -d "$exp" +%s) - $(date +%s)) / 86400 ))
  if [ "$days" -lt 14 ]; then record WARN "TLS certificate" "expires in $days days ($exp)"
  else record PASS "TLS certificate" "valid, expires in $days days"; fi
else
  record FAIL "TLS certificate" "could not read certificate"
fi

echo "SUMMARY|fails=$FAILS|warns=$WARNS"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  {
    echo "## Live site check: $FAILS failed, $WARNS warnings"
    echo
    echo "| Status | Check | Detail |"
    echo "|---|---|---|"
    printf '%s' "$ROWS"
  } >> "$GITHUB_STEP_SUMMARY"
fi
[ "$FAILS" -eq 0 ]
