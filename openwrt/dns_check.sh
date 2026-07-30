#!/bin/sh
# dns_check.sh - trace the DNS resolution call chain on OpenWrt / ImmortalWrt
#
#   curl -sS http://web-server/openwrt/dns_check.sh | sh -s -- example.com
#
#   ./dns_check.sh [options] <domain> [domain2 ...]
#    
# Options:
#   -s <ip>     resolver to treat as "the one under test" (default 127.0.0.1)
#   -r "<ips>"  reference resolvers   (default "223.5.5.5 1.1.1.1 8.8.8.8")
#   -t <sec>    per-query timeout     (default 5)
#   -n          no reference queries (fully offline / config-only inspection)
#   -h          help
#
# Safe: read-only, makes no changes. Only needs busybox + nslookup.

set -u

LOCAL_DNS="127.0.0.1"
REF_DNS="223.5.5.5 1.1.1.1 8.8.8.8"
TMOUT_S=5
DO_REF=1

TMP="/tmp/dns_check.$$"
trap 'rm -f "$TMP" "$TMP".rules "$TMP".conf' EXIT INT TERM

usage() {
	cat <<'EOF'
dns_check.sh - trace the DNS resolution call chain on OpenWrt / ImmortalWrt

Usage:
  ./dns_check.sh [options] <domain> [domain2 ...]

Options:
  -s <ip>     resolver to treat as "the one under test" (default 127.0.0.1)
  -r "<ips>"  reference resolvers   (default "223.5.5.5 1.1.1.1 8.8.8.8")
  -t <sec>    per-query timeout     (default 5)
  -n          no reference queries (fully offline / config-only inspection)
  -h          help

Safe: read-only, makes no changes. Only needs busybox + nslookup.
EOF
	exit 0
}

while getopts "s:r:t:nh" o 2>/dev/null; do
	case "$o" in
		s) LOCAL_DNS="$OPTARG" ;;
		r) REF_DNS="$OPTARG" ;;
		t) TMOUT_S="$OPTARG" ;;
		n) DO_REF=0 ;;
		h|*) usage ;;
	esac
done
shift $((OPTIND - 1))

[ $# -ge 1 ] || usage

# ---------------------------------------------------------------- output utils

title() { printf '\n===== %s =====\n' "$*"; }
sub()   { printf '\n--- %s ---\n' "$*"; }
info()  { printf '    %s\n' "$*"; }
ok()    { printf '[ OK ] %s\n' "$*"; }
bad()   { printf '[FAIL] %s\n' "$*"; }
warn()  { printf '[WARN] %s\n' "$*"; }
note()  { printf '[INFO] %s\n' "$*"; }

have() { command -v "$1" >/dev/null 2>&1; }

# old busybox timeout needs "-t", coreutils/newer busybox does not
TO=""
if have timeout; then
	if timeout "$TMOUT_S" true 2>/dev/null; then
		TO="timeout $TMOUT_S"
	elif timeout -t "$TMOUT_S" true 2>/dev/null; then
		TO="timeout -t $TMOUT_S"
	fi
fi

# ------------------------------------------------------------------ query core
# query <domain> <server>  ->  sets Q_STATUS, Q_IPS, Q_RAW
query() {
	_qd="$1"; _qs="$2"
	Q_RAW=$($TO nslookup "$_qd" "$_qs" 2>&1)
	# answer addresses: drop the "Address: <server>#53 / :53" echo line
	Q_IPS=$(printf '%s\n' "$Q_RAW" \
		| sed -n 's/^[Aa]ddress:[[:space:]]*//p' \
		| grep -v '[#:]53$' \
		| tr '\n' ' ' | sed 's/[[:space:]]*$//')

	case "$Q_RAW" in
		*NXDOMAIN*)                       Q_STATUS="NXDOMAIN" ;;
		*REFUSED*)                        Q_STATUS="REFUSED" ;;
		*SERVFAIL*|*"server failure"*)    Q_STATUS="SERVFAIL" ;;
		*"no servers could be reached"*|*"connection timed out"*|*"timed out"*|*"No response"*)
		                                  Q_STATUS="TIMEOUT" ;;
		*)
			if [ -n "$Q_IPS" ]; then Q_STATUS="OK"; else Q_STATUS="EMPTY"; fi ;;
	esac
	[ -n "$Q_RAW" ] || Q_STATUS="TIMEOUT"
}

# report_query <label> <domain> <server>
report_query() {
	query "$2" "$3"
	case "$Q_STATUS" in
		OK) ok "$1 @$3 -> $Q_IPS" ;;
		EMPTY) warn "$1 @$3 -> answered but no A/AAAA record" ;;
		*) bad "$1 @$3 -> $Q_STATUS" ;;
	esac
}

# ------------------------------------------------------- domain suffix helpers
# suffixes(): generate progressively shorter suffixes of a domain (FQDN -> TLD)
#   suffixes "sub.example.com" -> "com" "example.com" "sub.example.com"
suffixes() {
	_s="$1"
	while [ -n "$_s" ]; do
		printf '%s\n' "$_s"
		case "$_s" in
			*.*) _s=${_s#*.} ;;
			*)   _s="" ;;
		esac
	done
}

# --------------------------------------------------- config file discovery set
collect_conf() {
	: > "$TMP".conf
	for f in \
		/etc/config/dhcp \
		/etc/dnsmasq.conf /etc/dnsmasq.d/* \
		/var/etc/dnsmasq.conf.* /var/etc/dnsmasq.d/* \
		/tmp/etc/dnsmasq.conf.* \
		/tmp/dnsmasq.cfg*.d/* \
		/tmp/etc/passwall/acl/*/dnsmasq.conf \
		/tmp/etc/passwall*/dnsmasq*.conf \
		/tmp/etc/passwall*/dnsmasq.d/* \
		/etc/smartdns/* /etc/mosdns/* \
	; do
		[ -f "$f" ] && printf '%s\n' "$f" >> "$TMP".conf
	done
	# conf-dir= targets referenced by the generated dnsmasq config
	for g in /var/etc/dnsmasq.conf.*; do
		[ -f "$g" ] || continue
		for d in $(sed -n 's/^conf-dir=\([^,]*\).*/\1/p' "$g" 2>/dev/null); do
			[ -d "$d" ] || continue
			for f in "$d"/*; do
				[ -f "$f" ] && printf '%s\n' "$f" >> "$TMP".conf
			done
		done
	done
	sort -u "$TMP".conf 2>/dev/null || cat "$TMP".conf
}

# ------------------------------------------------------------ 1. system / host
title "1. Host & DNS daemon"

if [ -r /etc/os-release ]; then
	sed -n 's/^\(NAME\|VERSION\)=/    /p' /etc/os-release | tr -d '"'
fi
info "uname   : $(uname -srm 2>/dev/null)"
info "date    : $(date 2>/dev/null)"
have dnsmasq && info "dnsmasq : $(dnsmasq --version 2>/dev/null | head -1)"

sub "listeners on port 53"
if have netstat; then
	netstat -lnp 2>/dev/null | grep ':53[[:space:]]' | sed 's/^/    /'
elif have ss; then
	ss -lnup 2>/dev/null | grep ':53 ' | sed 's/^/    /'
else
	warn "neither netstat nor ss available"
fi

sub "DNS related processes"
ps w 2>/dev/null | grep -Ei 'dnsmasq|smartdns|mosdns|adguard|unbound|named|chinadns|dns2socks|https-dns|stubby|sing-box|xray|passwall' \
	| grep -v grep | sed 's/^/    /' || info "(none found)"

# ------------------------------------------------------- 2. stub resolver conf
title "2. Stub resolver / upstream configuration"

for f in /etc/resolv.conf /tmp/resolv.conf.d/resolv.conf.auto /tmp/resolv.conf.auto; do
	[ -f "$f" ] || continue
	sub "$f"
	grep -vE '^[[:space:]]*(#|$)' "$f" | sed 's/^/    /'
done

if have uci; then
	sub "uci: dnsmasq / dhcp DNS options"
	uci show dhcp 2>/dev/null \
		| grep -Ei '\.(server|noresolv|resolvfile|dnsforwardmax|rebind_protection|rebind_localhost|domain|address|ipset|nftset|filter_a|filter_aaaa|dnssec|localuse|strictorder|port|cachesize|boguspriv|dns|doh)' \
		| sed 's/^/    /'

	sub "uci: per-interface DNS (network)"
	uci show network 2>/dev/null | grep -Ei '\.(dns|peerdns|dns_search)' | sed 's/^/    /'

	if uci show passwall >/dev/null 2>&1; then
		sub "uci: passwall DNS mode"
		uci show passwall 2>/dev/null \
			| grep -Ei 'dns_mode|dns_shunt|remote_dns|direct_dns|chinadns|filter_proxy|dns_hosts|dns_query_strategy|enabled' \
			| sed 's/^/    /'
	fi
	for pkg in passwall2 openclash shadowsocksr smartdns mosdns adguardhome; do
		uci show "$pkg" >/dev/null 2>&1 && note "package '$pkg' present in uci - may intercept DNS"
	done
fi

sub "port 53 redirect / hijack rules"
_fw=0
if have iptables-save; then
	iptables-save 2>/dev/null | grep -E 'dport 53|--dport 53' | sed 's/^/    v4 /' && _fw=1
fi
if have nft; then
	nft list ruleset 2>/dev/null | grep -E '(dport|port).*53' | head -20 | sed 's/^/    nft /' && _fw=1
fi
[ "$_fw" = 1 ] || info "(no DNS redirect rules found / tools unavailable)"

# --------------------------------------------- 3. per-domain chain inspection
GLOBAL_VERDICT=0

for DOMAIN in "$@"; do
	title "3. Resolution chain for: $DOMAIN"

	# ---- 3a. local / static answers ----------------------------------------
	sub "3a. static (local) entries"
	STATIC_HIT=0
	for hf in /etc/hosts /tmp/hosts /tmp/hosts/* /var/hosts; do
		[ -f "$hf" ] || continue
		if grep -qi "[[:space:]]$DOMAIN\([[:space:]]\|$\)" "$hf" 2>/dev/null; then
			grep -i "[[:space:]]$DOMAIN\([[:space:]]\|$\)" "$hf" | sed "s|^|    $hf: |"
			STATIC_HIT=1
		fi
	done
	if have uci; then
		_ud=$(uci show dhcp 2>/dev/null | grep -i "=.*$DOMAIN" | grep -i 'domain\|address')
		if [ -n "$_ud" ]; then
			printf '%s\n' "$_ud" | sed 's/^/    uci: /'
			STATIC_HIT=1
		fi
	fi
	[ "$STATIC_HIT" = 1 ] && note "answered locally -> never forwarded upstream" \
		|| info "(no static host/address entry for this exact name)"

	# ---- 3b. domain specific forwarding rules ------------------------------
	sub "3b. domain-specific rules in dnsmasq configs"
	: > "$TMP".rules
	CONFS=$(collect_conf)
	for sfx in $(suffixes "$DOMAIN"); do
		case "$sfx" in *.*) : ;; *) continue ;; esac   # skip bare TLD noise
		for cf in $CONFS; do
			grep -nF -e "/$sfx/" -e "/*.$sfx/" "$cf" 2>/dev/null \
				| grep -viE '^[0-9]+:[[:space:]]*#' \
				| while IFS= read -r hit; do
					printf '%s\t%s\t%s\n' "$cf" "$sfx" "$hit" >> "$TMP".rules
				done
		done
	done

	RULE_COUNT=0
	SPEC_UPSTREAMS=""
	NO_UPSTREAM_RULE=0
	BLACKHOLE_RULE=0
	if [ -s "$TMP".rules ]; then
		while IFS="$(printf '\t')" read -r cf sfx hit; do
			RULE_COUNT=$((RULE_COUNT + 1))
			printf '    %s:%s\n' "$cf" "$hit"
			line=$(printf '%s' "$hit" | sed 's/^[0-9]*://')
			clean=$(printf '%s' "$line" | sed "s/[[:space:]\"']*$//")
			tgt=$(printf '%s' "$clean" | sed 's|/[[:space:]]*$||' | sed 's|.*/||')
			case "$tgt" in
				"$sfx"|"*.$sfx"|"")
					# nothing after the domain -> dnsmasq answers NXDOMAIN itself
					NO_UPSTREAM_RULE=1
					warn "  rule has NO upstream -> forced NXDOMAIN for this domain" ;;
				"#")
					note "  '#' = use the standard/global upstream servers" ;;
				0.0.0.0|::|127.0.0.1)
					BLACKHOLE_RULE=1
					warn "  rule blackholes the name to $tgt (ad/DNS block style)" ;;
				*)
					case "$clean" in
						*address=*) BLACKHOLE_RULE=1
							warn "  static address= override -> always returns $tgt" ;;
						*ipset=*|*nftset=*) note "  ipset/nftset tagging rule (routing, not resolution)" ;;
						*) SPEC_UPSTREAMS="$SPEC_UPSTREAMS $tgt" ;;
					esac ;;
			esac
		done < "$TMP".rules
	fi
	[ "$RULE_COUNT" = 0 ] && info "(none - this domain uses the global upstreams)"

	# dedupe upstream list
	SPEC_UPSTREAMS=$(printf '%s\n' $SPEC_UPSTREAMS 2>/dev/null | sort -u | tr '\n' ' ')

	# ---- 3c. query the resolver under test --------------------------------
	sub "3c. query the resolver under test"
	report_query "$DOMAIN" "$DOMAIN" "$LOCAL_DNS"
	LOCAL_STATUS="$Q_STATUS"; LOCAL_IPS="$Q_IPS"
	printf '%s\n' "$Q_RAW" | sed 's/^/       | /'

	# ---- 3d. query the domain specific upstreams directly -----------------
	SPEC_OK=0; SPEC_TOTAL=0
	if [ -n "$(printf '%s' "$SPEC_UPSTREAMS" | tr -d ' ')" ]; then
		sub "3d. domain-specific upstreams, queried directly"
		for up in $SPEC_UPSTREAMS; do
			_ip=$(printf '%s' "$up" | sed 's/#.*//')
			[ -n "$_ip" ] || continue
			SPEC_TOTAL=$((SPEC_TOTAL + 1))
			report_query "$DOMAIN" "$DOMAIN" "$_ip"
			[ "$Q_STATUS" = "OK" ] && SPEC_OK=$((SPEC_OK + 1))
		done
	fi

	# ---- 3e. global upstreams --------------------------------------------
	GLOB_OK=0; GLOB_TOTAL=0
	GLOBAL_UPS=$(cat /tmp/resolv.conf.d/resolv.conf.auto /tmp/resolv.conf.auto 2>/dev/null \
		| sed -n 's/^[[:space:]]*nameserver[[:space:]]*//p' \
		| grep -v '^127\.0\.0\.1$' | grep -v '^::1$' | sort -u | tr '\n' ' ')
	if have uci; then
		_us=$(uci show dhcp 2>/dev/null | sed -n "s/.*\.server='\([^/][^']*\)'/\1/p" | tr '\n' ' ')
		GLOBAL_UPS="$GLOBAL_UPS $_us"
	fi
	GLOBAL_UPS=$(printf '%s\n' $GLOBAL_UPS 2>/dev/null | sed 's/#.*//' | sort -u | tr '\n' ' ')
	if [ -n "$(printf '%s' "$GLOBAL_UPS" | tr -d ' ')" ]; then
		sub "3e. global upstreams, queried directly"
		for up in $GLOBAL_UPS; do
			GLOB_TOTAL=$((GLOB_TOTAL + 1))
			report_query "$DOMAIN" "$DOMAIN" "$up"
			[ "$Q_STATUS" = "OK" ] && GLOB_OK=$((GLOB_OK + 1))
		done
	fi

	# ---- 3f. reference resolvers -----------------------------------------
	REF_OK=0; REF_TOTAL=0; REF_IPS=""
	if [ "$DO_REF" = 1 ]; then
		sub "3f. reference resolvers (ground truth)"
		for up in $REF_DNS; do
			REF_TOTAL=$((REF_TOTAL + 1))
			report_query "$DOMAIN" "$DOMAIN" "$up"
			if [ "$Q_STATUS" = "OK" ]; then
				REF_OK=$((REF_OK + 1))
				[ -n "$REF_IPS" ] || REF_IPS="$Q_IPS"
			fi
		done
	fi

	# ---- 3g. flags that can turn a good answer into NXDOMAIN -------------
	sub "3g. answer-filtering options in effect"
	FLAGS=""
	for cf in $CONFS; do
		case "$cf" in /etc/config/dhcp) continue ;; esac
		_f=$(grep -hoE '^(stop-dns-rebind|rebind-domain-ok|domain-needed|bogus-priv|filter-aaaa|filter-A|dnssec|no-negcache|localise-queries|strict-order|local=/[^/]*/)' "$cf" 2>/dev/null)
		FLAGS="$FLAGS $_f"
	done
	FLAGS=$(printf '%s\n' $FLAGS 2>/dev/null | sort -u | tr '\n' ' ')
	[ -n "$(printf '%s' "$FLAGS" | tr -d ' ')" ] && info "$FLAGS" || info "(none)"
	case " $FLAGS " in
		*stop-dns-rebind*) note "stop-dns-rebind drops upstream answers pointing to private IPs" ;;
	esac
	case " $FLAGS " in
		*filter-aaaa*) note "filter-aaaa strips IPv6 answers" ;;
	esac

	# ---- 3h. verdict ------------------------------------------------------
	sub "3h. verdict for $DOMAIN"
	# order-insensitive IP set comparison
	_l=$(printf '%s\n' $LOCAL_IPS 2>/dev/null | sort -u | tr '\n' ' ')
	_r=$(printf '%s\n' $REF_IPS 2>/dev/null | sort -u | tr '\n' ' ')
	if [ "$LOCAL_STATUS" = "OK" ]; then
		if [ "$REF_OK" -gt 0 ] && [ -n "$REF_IPS" ] && [ "$_l" != "$_r" ]; then
			warn "resolves, but differs from reference (split-horizon / local override / DNS pollution)"
			info "local: $LOCAL_IPS"
			info "ref  : $REF_IPS"
		else
			ok "resolution chain healthy"
		fi
	else
		GLOBAL_VERDICT=1
		bad "$LOCAL_DNS returns $LOCAL_STATUS for $DOMAIN"
		if [ "$NO_UPSTREAM_RULE" = 1 ]; then
			bad "ROOT CAUSE: a domain-specific rule with no upstream forces NXDOMAIN."
		elif [ "$BLACKHOLE_RULE" = 1 ]; then
			bad "ROOT CAUSE: an address=/blackhole rule overrides this name."
		elif [ "$SPEC_TOTAL" -gt 0 ] && [ "$SPEC_OK" = 0 ]; then
			bad "ROOT CAUSE: domain-specific rule(s) send this domain only to$SPEC_UPSTREAMS,"
			bad "            and none of those upstreams answer it (see 3d)."
			if [ "$REF_OK" -gt 0 ]; then
				info "Reference resolvers DO resolve it -> the rule, not the domain, is broken."
			fi
			info "Fix (adjust index/value to the rule printed in 3b):"
			info "  uci show dhcp | grep -n \"$DOMAIN\""
			info "  uci del_list dhcp.@dnsmasq[0].server='<exact value above>'"
			info "  # or point it at a reachable resolver:"
			info "  uci add_list dhcp.@dnsmasq[0].server='/<domain>/223.5.5.5'"
			info "  uci commit dhcp; /etc/init.d/dnsmasq restart"
			info "  # passwall/openclash rebuild their own dnsmasq conf from uci:"
			info "  [ -x /etc/init.d/passwall ] && /etc/init.d/passwall restart"
		elif [ "$GLOB_TOTAL" -gt 0 ] && [ "$GLOB_OK" = 0 ] && [ "$REF_OK" -gt 0 ]; then
			bad "ROOT CAUSE: the global upstreams ($GLOBAL_UPS) fail while public resolvers work."
			info "Check WAN DNS / ISP resolver reachability, or set a working upstream."
		elif [ "$REF_OK" = 0 ] && [ "$DO_REF" = 1 ]; then
			warn "No resolver answered, including public ones -> domain may really not exist,"
			warn "or all outbound DNS (udp/53) is blocked. Verify from another network."
		else
			warn "No single obvious cause. Re-run the local query with dnsmasq logging:"
			info "  uci set dhcp.@dnsmasq[0].logqueries=1; uci commit dhcp"
			info "  /etc/init.d/dnsmasq restart; logread -f | grep dnsmasq"
			info "  # then repeat the query and watch which upstream is used"
			info "  uci del dhcp.@dnsmasq[0].logqueries; uci commit dhcp; /etc/init.d/dnsmasq restart"
		fi
	fi
done

# --------------------------------------------------------------- 4. chain recap
title "4. Call chain summary"
cat <<'EOF'
    client
      -> /etc/resolv.conf nameserver            (section 2)
      -> [firewall dpt:53 redirect, if any]     (section 2)
      -> listener on :53  (dnsmasq / AdGuard / smartdns / passwall dnsmasq)
                                                (section 1)
      -> static answer?  hosts / address= / uci domain
                                                (section 3a)
      -> domain-specific rule?  server=/domain/upstream
                                                (section 3b/3d)
      -> otherwise global upstreams from resolv.conf.auto + uci
                                                (section 3e)
      -> answer filters: stop-dns-rebind, filter-aaaa, dnssec ...
                                                (section 3g)
EOF

printf '\n'
[ "$GLOBAL_VERDICT" = 0 ] && ok "all checked domains resolved" || bad "problem(s) found - see verdict sections"
exit "$GLOBAL_VERDICT"
