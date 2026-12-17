#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034 # test commands are single-quoted on purpose; eval runs them with PLUTIL and PB set
# Differential tests: Apple's plutil/PlistBuddy vs the stand-ins in ../tools. macOS only (needs Apple's tools).
# Each case runs the same command on identical copies of a fixture, then compares stdout, stderr,
# exit status, resulting file format (xml/binary) and resulting content (plutil -convert xml1 -o -).
# Exits non-zero if any case differs.
HERE="$(cd "$(dirname "$0")" && pwd)"
TOOLS="$HERE/../tools"
A_PLUTIL=/usr/bin/plutil; A_PB=/usr/libexec/PlistBuddy
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
pass=0; fail=0

mkfix() {  # mkfix DIR KIND  -> DIR/f.plist
  mkdir -p "$1"; cd "$1" || exit 1
  case "$2" in
    xml|bin)
      cat > f.plist <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleName</key>
	<string>Loop &amp; Co</string>
	<key>Count</key>
	<integer>3</integer>
	<key>Flag</key>
	<true/>
	<key>Ratio</key>
	<real>1.5</real>
	<key>When</key>
	<date>2026-01-02T03:04:05Z</date>
	<key>Blob</key>
	<data>AQIDBA==</data>
	<key>List</key>
	<array>
		<string>one</string>
		<integer>2</integer>
		<dict><key>k</key><string>v</string></dict>
	</array>
	<key>Nested</key>
	<dict>
		<key>inner</key>
		<string>x y</string>
	</dict>
	<key>Empty</key>
	<array/>
</dict>
</plist>
EOF
      [ "$2" = bin ] && $A_PLUTIL -convert binary1 f.plist ;;
    none) ;;
  esac
  cd "$W" || exit 1
}

run_side() {  # run_side DIR PLUTIL PB CMD
  ( cd "$1" || exit 1; PLUTIL="$2" PB="$3"; eval "$4" ) >"$1.out" 2>"$1.err" </dev/null
  echo $? >"$1.rc"
  if [ -f "$1/f.plist" ]; then
    head -c 6 "$1/f.plist" | grep -q bplist && echo binary >"$1.fmt" || echo xml >"$1.fmt"
    $A_PLUTIL -convert xml1 -o - "$1/f.plist" >"$1.content" 2>&1
  else echo nofile >"$1.fmt"; : >"$1.content"; fi
}

t() {  # t NAME FIXTURE CMD   (CMD uses $PLUTIL / $PB and file f.plist)
  local name="$1" fix="$2" cmd="$3" d bad=""
  d="$W/$name"; rm -rf "$d"; mkdir -p "$d"
  mkfix "$d/a" "$fix"; mkfix "$d/b" "$fix"
  run_side "$d/a" "$A_PLUTIL" "$A_PB" "$cmd"
  run_side "$d/b" "$TOOLS/plutil" "$TOOLS/PlistBuddy" "$cmd"
  if [ -n "$SORT" ]; then for s in a b; do sort -o "$d/$s.out" "$d/$s.out"; done; fi
  for k in out err rc fmt content; do
    cmp -s "$d/a.$k" "$d/b.$k" || { bad="$bad $k"; }
  done
  if [ -z "$bad" ]; then pass=$((pass+1)); echo "ok   $name"
  else
    fail=$((fail+1)); echo "FAIL $name (differs:$bad)"
    for k in $bad; do echo "  --- $k: apple vs stand-in"; diff "$d/a.$k" "$d/b.$k" | head -12 | sed 's/^/  /'; done
  fi
}

for f in xml bin; do
  # plutil -replace / -create / -p
  t "plutil-replace-string-$f"      $f '$PLUTIL -replace NewKey -string "hello" f.plist'
  t "plutil-replace-spaces-$f"      $f '$PLUTIL -replace NewKey -string "a  b   c" f.plist'
  t "plutil-replace-existing-$f"    $f '$PLUTIL -replace CFBundleName -string "New Name" f.plist'
  t "plutil-replace-replaces-int-$f" $f '$PLUTIL -replace Count -string 7 f.plist'
  t "plutil-replace-empty-$f"       $f '$PLUTIL -replace NewKey -string "" f.plist'
  t "plutil-replace-special-$f"     $f '$PLUTIL -replace NewKey -string "<a>&\"é'"'"'" f.plist'
  t "plutil-replace-path-$f"        $f '$PLUTIL -replace Src -string "$PWD" f.plist; $PLUTIL -replace Src -string x f.plist'
  t "plutil-replace-date-iso-$f"    $f '$PLUTIL -replace Exp -date "2026-12-17T10:11:12Z" f.plist'
  t "plutil-replace-date-existing-$f" $f '$PLUTIL -replace When -date "2030-05-06T07:08:09Z" f.plist'
  t "plutil-replace-bool-$f"        $f '$PLUTIL -replace Dirty -bool true f.plist; $PLUTIL -replace Clean -bool false f.plist; $PLUTIL -replace D3 -bool YES f.plist'
  t "plutil-replace-date-utc-$f"    $f '$PLUTIL -replace Exp -date "$(date -u +%Y-%m-%dT%H:%M:%SZ)" f.plist'
  t "plutil-no-file-$f"             $f '$PLUTIL -replace K -string v'
  t "plutil-no-args-$f"             $f '$PLUTIL'
  t "plutil-p-no-file-$f"           $f '$PLUTIL -p'
  t "plutil-replace-missing-arg-$f" $f '$PLUTIL -replace Exp -string f.plist'
  t "plutil-print-$f"               $f '$PLUTIL -p f.plist'
  t "plutil-print-stdin-$f"         $f '$PLUTIL -p - < f.plist'
  t "plutil-print-pipe-expdate-$f"  $f '$PLUTIL -p - < f.plist | grep When | cut -b 23-'
  t "plutil-print-then-replace-$f"  $f '$PLUTIL -replace X -string y f.plist; $PLUTIL -p f.plist'
  # PlistBuddy
  t "pb-print-string-$f"            $f '$PB -c "Print :CFBundleName" f.plist'
  t "pb-print-int-$f"               $f '$PB -c "Print :Count" f.plist'
  t "pb-print-missing-$f"           $f '$PB -c "Print :Nope" f.plist 2>/dev/null || echo failed'
  t "pb-print-missing-stderr-$f"    $f '$PB -c "Print :Nope" f.plist'
  t "pb-print-nested-leaf-$f"       $f '$PB -c "Print :Nested:inner" f.plist'
  SORT=1 t "pb-print-whole-$f"      $f '$PB -c "Print" f.plist'
  t "pb-print-types-$f"             $f '$PB -c "Print :Ratio" f.plist; $PB -c "Print :Flag" f.plist; $PB -c "Print :Blob" f.plist; $PB -c "Print :When" f.plist; $PB -c "Print :List:2:k" f.plist; $PB -c "Print :List:9" f.plist'
  t "pb-print-dict-$f"              $f '$PB -c "Print :Nested" f.plist'
  t "pb-print-array-$f"             $f '$PB -c "Print :List" f.plist'
  t "pb-print-empty-array-$f"       $f '$PB -c "Print :Empty" f.plist'
  t "pb-print-guard-$f"             $f 'if $PB -c "Print :Nested" f.plist 2>/dev/null; then echo yes; else echo no; fi'
  t "pb-print-guard-missing-$f"     $f 'if $PB -c "Print :Nope" f.plist 2>/dev/null; then echo yes; else echo no; fi'
  t "pb-delete-$f"                  $f '$PB -c "Delete :Nested" f.plist'
  t "pb-delete-missing-$f"          $f '$PB -c "Delete :Nope" f.plist'
  t "pb-delete-missing-or-true-$f"  $f '$PB -c "Delete :Nope" f.plist 2>/dev/null || true'
  t "pb-add-array-append-$f"        $f '$PB -c "Delete :Cust" f.plist 2>/dev/null || true; $PB -c "Add :Cust array" f.plist; $PB -c "Add :Cust: string abc" f.plist; $PB -c "Add :Cust: string def ghi" f.plist; $PB -c "Print :Cust" f.plist'
  t "pb-add-existing-key-$f"        $f '$PB -c "Add :CFBundleName string zzz" f.plist'
  t "pb-add-existing-array-$f"      $f '$PB -c "Add :List array" f.plist'
  t "pb-add-string-spaces-$f"       $f '$PB -c "Add :S string two words here" f.plist; $PB -c "Print :S" f.plist'
  t "pb-add-string-empty-$f"        $f '$PB -c "Add :S string" f.plist; $PB -c "Print :S" f.plist'
  SORT=1 t "pb-add-dict-tree-$f"           $f '$PB -c "Add :Sub dict" f.plist; $PB -c "Add :Sub:mod dict" f.plist; $PB -c "Add :Sub:mod:branch string main" f.plist; $PB -c "Add :Sub:mod:commit_sha string abc123 def" f.plist; $PB -c "Print :Sub" f.plist'
  t "pb-add-under-missing-$f"       $f '$PB -c "Add :Nope:child string x" f.plist'
  t "pb-add-under-string-$f"        $f '$PB -c "Add :CFBundleName:child string x" f.plist'
  t "pb-add-dict-existing-$f"       $f '$PB -c "Add :Nested dict" f.plist'
  t "pb-add-nested-existing-$f"     $f '$PB -c "Add :Nested:inner string q" f.plist'
  t "pb-add-append-to-missing-$f"   $f '$PB -c "Add :Nope: string x" f.plist'
  t "pb-add-append-to-dict-$f"      $f '$PB -c "Add :Nested: string x" f.plist'
  t "pb-add-string-multispace-$f"   $f '$PB -c "Add :S string a  b   c" f.plist; $PB -c "Print :S" f.plist'
  t "pb-add-bad-type-$f"            $f '$PB -c "Add :S frob x" f.plist'
  t "pb-fail-then-ok-$f"            $f '$PB -c "Delete :Nope" -c "Add :Ok string y" -c "Print :Ok" f.plist'
  t "pb-print-nothing-written-$f"   $f '$PB -c "Print :CFBundleName" f.plist'
  t "pb-no-args-$f"                 $f '$PB 2>&1 | head -1'
  t "pb-multi-c-$f"                 $f '$PB -c "Add :A array" -c "Add :A: string 1" -c "Print :A" f.plist'
  t "pb-bad-command-$f"             $f '$PB -c "Frobnicate :A" f.plist'
  # integration: the real scripts' sequence
  t "loop-sequence-$f"              $f '$PLUTIL -replace com-loopkit-Loop-git-revision -string abc1234 f.plist; $PLUTIL -replace com-loopkit-Loop-build-date -string "$(LC_ALL=C date -u)" f.plist; $PLUTIL -replace com-loopkit-Loop-profile-expiration -date 2027-03-04T05:06:07Z f.plist; $PB -c "Delete :cust" f.plist 2>/dev/null || true; $PB -c "Add :cust array" f.plist; $PB -c "Add :cust: string org.x.y" f.plist; if $PB -c "Print :subs" f.plist 2>/dev/null; then $PB -c "Delete :subs" f.plist; fi; $PB -c "Add :subs dict" f.plist; $PB -c "Add :subs:LoopKit dict" f.plist; $PB -c "Add :subs:LoopKit:branch string dev" f.plist; $PB -c "Add :subs:LoopKit:commit_sha string 0123abc" f.plist'
done

# missing file / create (no fixture)
t "plutil-create-xml1"            none '$PLUTIL -create xml1 f.plist'
t "plutil-create-then-replace"    none '$PLUTIL -create xml1 f.plist; $PLUTIL -replace K -string "a b" f.plist; $PLUTIL -p f.plist'
t "plutil-create-overwrites"      xml  '$PLUTIL -create xml1 f.plist'
t "plutil-replace-missing-file"   none '$PLUTIL -replace K -string v f.plist'
t "plutil-replace-date-missing-file" none '$PLUTIL -replace K -date 2026-01-01T00:00:00Z f.plist'
t "plutil-print-missing-file"     none '$PLUTIL -p f.plist'
t "plutil-print-stdin-empty"      none '$PLUTIL -p - </dev/null'
t "pb-print-missing-file"         none '$PB -c "Print :K" f.plist'
t "pb-print-missing-file-guard"   none 'if $PB -c "Print :K" f.plist 2>/dev/null; then echo yes; else echo no; fi'
t "pb-delete-missing-file"        none '$PB -c "Delete :K" f.plist'
t "pb-add-missing-file"           none '$PB -c "Add :K string v" f.plist'

# plutil -p on a stream produced by another tool (security cms -D | plutil -p -)
t "plutil-print-stdin-pipe-xml"   xml  'cat f.plist | $PLUTIL -p -'
t "plutil-print-stdin-pipe-bin"   bin  'cat f.plist | $PLUTIL -p -'

# create then PlistBuddy on an empty plist; create then binary
t "create-then-pb"                none '$PLUTIL -create xml1 f.plist; $PB -c "Add :A array" -c "Add :A: string x" f.plist; $PB -c "Print :A" f.plist'

# Known difference: Apple's plutil crashes (SIGTRAP) on -date values that are not YYYY-MM-DDTHH:MM:SSZ,
# including the raw output of `date`. The stand-in exits 1 with a message. Both must fail and leave the file unchanged.
for tool in "$A_PLUTIL" "$TOOLS/plutil"; do
  d="$W/baddate"; rm -rf "$d"; mkfix "$d" xml; cp "$d/f.plist" "$d/orig"
  ( cd "$d" && "$tool" -replace Exp -date "$(date)" f.plist ) 2>/dev/null; rc=$?
  if [ "$rc" -ne 0 ] && cmp -s "$d/f.plist" "$d/orig"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL baddate ($tool rc=$rc)"; fi
done
echo "ok   bad -date: both fail, file untouched (Apple traps, stand-in exits 1)"

echo; echo "passed $pass, failed $fail"
[ "$fail" -eq 0 ]
