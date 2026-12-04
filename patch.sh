#!/bin/sh
# Rebuilds ani-cli from ani-cli.upstream with the fork's additions.
# ./patch.sh [--pull] [--install]
#   --pull     fetch the latest upstream ani-cli into ani-cli.upstream first
#   --install  copy the result to ~/.local/bin/scripts/ani-cli-mpv
set -eu
cd "$(dirname "$0")"

pull=0 inst=0
for a; do
    case "$a" in
        --pull) pull=1 ;;
        --install) inst=1 ;;
        *) printf 'usage: %s [--pull] [--install]\n' "$0" >&2 && exit 2 ;;
    esac
done

src=ani-cli.upstream out=ani-cli
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

if [ "$pull" = 1 ]; then
    curl -fsSL https://raw.githubusercontent.com/pystardust/ani-cli/master/ani-cli -o "$tmp/up"
    grep -q '^version_number=' "$tmp/up" || { echo "pull: not an ani-cli script" >&2 && exit 1; }
    cp "$tmp/up" "$src"
fi
[ -f "$src" ] || { echo "missing $src (run with --pull)" >&2 && exit 1; }

cat >"$tmp/top" <<'EOF'

# fork: added by patch.sh
fork_a4k=0 fork_ui="" fork_title="" fork_args=""
fork_shaders="~~/shaders/Anime4K_Clamp_Highlights.glsl:~~/shaders/Anime4K_Restore_CNN_VL.glsl:~~/shaders/Anime4K_Upscale_CNN_x2_VL.glsl:~~/shaders/Anime4K_AutoDownscalePre_x2.glsl:~~/shaders/Anime4K_AutoDownscalePre_x4.glsl:~~/shaders/Anime4K_Upscale_CNN_x2_M.glsl"
fork_quote() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }
fork_need() { [ "$1" -ge 2 ] || { printf 'missing argument!\n' >&2 && exit 1; }; }
while [ $# -gt 0 ]; do
    case "$1" in
        -4 | --anime4k) fork_a4k=1 ;;
        --title) fork_need $# && fork_title="$2" && shift ;;
        --ui) fork_need $# && fork_ui="$2" && shift ;;
        -U | --update) printf 'This is the patched fork: update it with patch.sh --pull --install\n' >&2 && exit 1 ;;
        -q | --quality | -S | --select-nth | -e | --episode | -r | --range)
            fork_need $# && fork_args="$fork_args $(fork_quote "$1") $(fork_quote "$2")" && shift ;;
        *) fork_args="$fork_args $(fork_quote "$1")" ;;
    esac
    shift
done
eval "set -- $fork_args"
fork_mpv="--ytdl=no --script-opts-append=refract-stream=yes"
[ "$fork_a4k" = 1 ] && fork_mpv="$fork_mpv --glsl-shaders=$fork_shaders"

fork_tee() {
    case "$*" in
        */search*) $fork_curl "$@" | tee "$fork_page" ;;
        *) $fork_curl "$@" ;;
    esac
}

# miruro id, cover, colour, format, year, sub eps, dub eps, score, status, tmdb (tv:id or movie:id), romaji, english
fork_meta() {
    grep 'items:\[' "$1" | sed 's/.*items:\[//; s/\],entityItems:.*//; s/},{id:"/}\n{id:"/g' | awk '
        function v(k, s) {
            if (!match($0, "[{,]" k ":\"?[^\",}]*")) return ""
            s = substr($0, RSTART + length(k) + 2, RLENGTH - length(k) - 2)
            sub(/^"/, "", s)
            return s
        }
        function n(k, e) {
            if (!match($0, "episode_counts:{[^}]*}")) return ""
            e = substr($0, RSTART, RLENGTH)
            if (!match(e, "[{,]" k ":[0-9]+")) return ""
            return substr(e, RSTART + length(k) + 2, RLENGTH - length(k) - 2)
        }
        function q(k) { return match($0, "[{,]" k ":\"[^\"]*") ? substr($0, RSTART + length(k) + 3, RLENGTH - length(k) - 3) : "" }
        function z(s) { return s == "null" ? "" : s }
        function t(s) {
            if (!match($0, "tmdb_(tv|movie):\\[\"[0-9]+")) return ""
            s = substr($0, RSTART + 5, RLENGTH - 5)
            sub(/:\["/, ":", s)
            return s
        }
        v("id") != "" {
            printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n", v("id"), v("cover_url"), v("cover_color"), v("format"),
                z(v("season_year")), n("sub"), n("dub"), z(v("average_score")), v("status"), t(), q("romaji"), q("english")
        }'
}

# $1 = rows, $2 = field holding the ani-cli id, $3 = fork_meta output
fork_join() {
    awk -F '\t' -v OFS='\t' -v k="$2" 'FILENAME == ARGV[1] { m[$1] = $0; next }
        { split($k, p, ":"); r = $0; if (p[2] in m) { x = m[p[2]]; sub(/^[^\t]*\t/, "", x); r = r OFS x }; print r }' "$3" "$1"
}

fork_run() {
    fork_curl=$curl_exe
    curl_exe=fork_tee
    fork_page=$(mktemp)
    trap 'rm -f "$fork_page" "$fork_page".*' EXIT
    case "$fork_ui" in
        search)
            [ -n "$query" ] || die "missing query"
            miruro_search "$query" >"$fork_page.list" || exit 1
            fork_meta "$fork_page" >"$fork_page.meta"
            fork_join "$fork_page.list" 1 "$fork_page.meta"
            ;;
        episodes)
            [ -n "$query" ] || die "missing id"
            miruro_episodes "$query"
            ;;
        continue)
            case "$query" in '' | *[!0-9]*) query=12 ;; esac
            tail -n "$query" "$histfile" >"$fork_page.hist"
            _n=0
            while IFS="$(printf '\t')" read -r ep_no anime_id anime_title _ || [ -n "$ep_no" ]; do
                _n=$((_n + 1))
                (
                    fork_page="$fork_page.$_n"
                    _al=${anime_id#al:}
                    _q=$(printf '%s' "$anime_title" | sed -E 's/ \([0-9]*\}? episodes\)//; s/ \([0-9]{4}\)$//')
                    _hits=$(miruro_search "$_q") || exit 0
                    fork_meta "$fork_page" >"$fork_page.meta"
                    case "$_al" in
                        *[!0-9]*)
                            _mid=$(awk -F '\t' -v t="$_q" 'tolower($11) == tolower(t) || tolower($12) == tolower(t) { print $1; exit }' "$fork_page.meta")
                            [ -n "$_mid" ] && _addr=$(printf '%s\n' "$_hits" | grep -m 1 -F ":$_mid:" | cut -f 1)
                            ;;
                        *) _addr=$(printf '%s\n' "$_hits" | grep -m 1 "^$_al:" | cut -f 1) ;;
                    esac
                    [ -n "$_addr" ] || exit 0
                    _next=$(miruro_episodes "$_addr" | grep -A 1 -Fx "$ep_no" | sed -n 2p)
                    [ -n "$_next" ] || exit 0
                    _t=$(printf '%s\n' "$_hits" | grep -m 1 -F "$_addr	" | cut -f 2)
                    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$_n" "$_addr" "${_t:-$_q}" "$_next" "$ep_no" "$anime_id" >"$fork_page.row"
                    fork_join "$fork_page.row" 2 "$fork_page.meta" >"$fork_page.out"
                ) &
                [ $((_n % 4)) -eq 0 ] && wait
            done <"$fork_page.hist"
            wait
            cat "$fork_page".*.out 2>/dev/null | sort -t "$(printf '\t')" -k1,1nr | cut -f 2-
            ;;
        forget)
            [ -n "$query" ] || die "missing history id"
            grep -vF "	$query	" "$histfile" >"$fork_page"
            cat "$fork_page" >"$histfile"
            ;;
        play)
            anime_id=$query
            [ -n "$anime_id" ] || die "missing id"
            [ -n "$ep_no" ] || die "missing episode (-e)"
            anime_title=${fork_title:-$(grep -m 1 -F "	al:${anime_id%%:*}	" "$histfile" | cut -f 3)}
            anime_title=${anime_title:-$anime_id}
            ep_list="$(miruro_episodes "$anime_id")" || exit 1
            printf "%s\n" "$ep_list" | grep -qFx "$ep_no" || die "Invalid episode!"
            curl_exe=$fork_curl
            case "$player_function" in debug | download) ;; *) dep_ch "${player_function%% *}" ;; esac
            play_episode
            ;;
        *) die "unknown --ui command: $fork_ui (search, episodes, continue, forget, play)" ;;
    esac
    exit 0
}
# fork: end
EOF

cat >"$tmp/run" <<'EOF'
[ -n "$fork_ui" ] && fork_run
EOF

cat >"$tmp/help" <<'EOF'
      -4, --anime4k
        Play with Anime4K Mode A shaders (mpv and syncplay)
      --ui <search|episodes|continue|forget|play>
        Tab separated output for scripts: search <query>, episodes <id>, continue [recent, 12] (adds the history id), forget <history id>, play <id> -e <ep> [--title <name>]
EOF

top='^version_number='
grep -q "$top" "$src" || top='^#!'
run='^info "Checking dependencies'
grep -q "$run" "$src" || run='^case "\$source" in'
grep -q "$run" "$src" || { echo "no place for the --ui hook found" >&2 && exit 1; }

awk -v top="$top" -v run="$run" -v ftop="$tmp/top" -v frun="$tmp/run" -v fhelp="$tmp/help" '
    function put(f, l) { while ((getline l <f) > 0) print l; close(f) }
    $0 ~ run && !r { put(frun); r = 1 }
    /\$skip_flag/ && !/skip_flag=/ { gsub(/\$skip_flag/, "$skip_flag $fork_mpv"); p++ }
    { print }
    $0 ~ top && !t { put(ftop); t = 1 }
    /Play dubbed version/ && !h { put(fhelp); h = 1 }
    END { print p >"/dev/stderr" }
' "$src" >"$tmp/out" 2>"$tmp/count"

players=$(cat "$tmp/count")
[ "$players" -ge 1 ] || { echo "no player lines with \$skip_flag found, add \$fork_mpv by hand" >&2 && exit 1; }
grep -q 'yncpla.*fork_mpv' "$tmp/out" || echo "warning: the syncplay line did not get \$fork_mpv" >&2
sh -n "$tmp/out"

cp "$tmp/out" "$out"
chmod +x "$out"
printf 'patched %s (%s player lines, upstream %s)\n' "$out" "$players" "$(sed -nE 's/^version_number="([^"]+)"/\1/p' "$src")"

if [ "$inst" = 1 ]; then
    install -Dm755 "$out" "$HOME/.local/bin/scripts/ani-cli-mpv"
    echo "installed ~/.local/bin/scripts/ani-cli-mpv"
fi
