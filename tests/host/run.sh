#!/bin/sh
# Host tests: player.c, cloud.c and rtnl.c built for the PC with stubs for
# FreeRTOS, FatFs, SimpleLink and the other modules, run with the address
# and undefined-behaviour sanitizers.
# usage: tests/host/run.sh <content file with three chapters, e.g. from tools/taftest>
# SPDX-License-Identifier: GPL-3.0-or-later
set -e
TAF=$(readlink -f "$1")
cd "$(dirname "$0")/../.."
T=tests/host; B=build/host; O=third_party/opus-1.1
mkdir -p $B/card/CONTENT/D4C3B2A1 && cp "$TAF" $B/card/CONTENT/D4C3B2A1/500304E0
export ASAN_OPTIONS=detect_leaks=0
# player_test in a pipeline: the pipeline's status is the last command's,
# so a failed run leaves a mark that the end of the script checks.
rm -f $B/player.failed
pt() { $B/player_test "$@" || { echo "FAIL: player_test $* ($?)"; touch $B/player.failed; }; }
SAN="-fsanitize=address,undefined -fno-sanitize-recover=all -g -O1 -w -Uunix -DCFW_DEBUG=2"
DEF="-DCFW_BUILD_TIME=1791775993u -DCFW_REVISION=\"test\" -DCFW_VERSION=\"0.1.0\" -DCFW_BUILD_DATE=\"x\""
gcc $SAN $DEF -DCFW_RAM_STREAM=1 -DFIXED_POINT -DDISABLE_FLOAT_API -DOPUS_BUILD -DVAR_ARRAYS -DHAVE_LRINTF -I$T/player/inc -Itests/host/inc -Isrc -Isrc/cc3200 -I$O/include -I$O/celt -I$O/silk -I$O \
  -o $B/player_test $T/player/harness.c src/player.c src/gres.c src/sfx.c src/xplay.c src/ext.c src/crc32.c src/taf.c $O/celt/bands.c $O/celt/celt.c $O/celt/celt_decoder.c $O/celt/cwrs.c \
  $O/celt/entcode.c $O/celt/entdec.c $O/celt/entenc.c $O/celt/kiss_fft.c $O/celt/laplace.c $O/celt/mathops.c $O/celt/mdct.c \
  $O/celt/modes.c $O/celt/pitch.c $O/celt/celt_lpc.c $O/celt/quant_bands.c $O/celt/rate.c $O/celt/vq.c $O/src/opus.c \
  $O/src/opus_decoder.c third_party/opus_glue/silk_stub.c -lm
echo "== player: play, chapters, wind, removal, resume"
pt $B/card "0S,0P,5000F,10000F,15000B,17000B,40000W,45000V,50000R,0P,60000B" | grep -v "end-of-stream\|box activity\|SOUND limits\|LED level"
echo "== player: prompt during content, removal held by an online round"
pt $B/card "0S,0P,3000X,8000R" | grep -v "end-of-stream\|box activity"
echo "== player: critical battery during content: no restart of the content after prompt 9"
rm -rf $B/pcard && mkdir -p $B/pcard/CONTENT/D4C3B2A1 $B/pcard/CONTENT/00000000 && cp "$TAF" $B/pcard/CONTENT/D4C3B2A1/500304E0 && cp "$TAF" $B/pcard/CONTENT/00000000/00000009
$B/player_test $B/pcard "0S,0P,3000C,20000R" > $B/critical.log
grep "^---\|sound prompt\|pl: play\|pl: prompt at" $B/critical.log
[ "$(grep -c "pl: play" $B/critical.log)" = 1 ] || { echo "FAIL: the content started again after prompt 9"; exit 1; }
HOLD=2000:6000 pt $B/card "0S,0P,3000R" | grep -v "end-of-stream\|box activity" | tail -3
echo "== player: download of a missing content completes: chime 7 for every audio_id"
D=$B/dcard; rm -rf $D && mkdir -p $D/CONTENT/D4C3B2A1
CLOUD=dl:$TAF $B/player_test $D "0S,0P,30000R" > $B/download.log
grep "download done\|download complete\|CHIME 7" $B/download.log
grep -q "CHIME 7" $B/download.log || { echo "FAIL: no chime 7 after the download"; exit 1; }
echo "== player: a connection being set up is waited for before the content request, at most 5 s"
rm -rf $D && mkdir -p $D/CONTENT/D4C3B2A1
JOIN_MS=2000 CLOUD=dl:$TAF $B/player_test $D "0S,0P,30000R" > $B/join.log
grep -q "^\[  20[0-9][0-9]\] STUB cloud_content .* downloading" $B/join.log || { echo "FAIL: content not requested when the connection came"; exit 1; }
rm -rf $D && mkdir -p $D/CONTENT/D4C3B2A1
JOIN_MS=60000 $B/player_test $D "0S,0P,8000R" > $B/nojoin.log
grep "STUB cloud_content\|sound prompt" $B/nojoin.log
grep -q "^\[  50[0-9][0-9]\] STUB cloud_content .* fails" $B/nojoin.log || { echo "FAIL: no bounded wait for the connection"; exit 1; }
IDLETIME=1 JOIN_MS=60000 $B/player_test $D "0S,0P,2000R,8000R" > $B/joinrm.log
grep -q "STUB cloud_content" $B/joinrm.log && { echo "FAIL: content requested after the removal"; exit 1; }
echo "== player: content with no-store plays from RAM: nothing on the card, no jump, memory released"
rm -rf $D && mkdir -p $D/CONTENT/D4C3B2A1
CLOUD=ram:$TAF DLRATE=2000 $B/player_test $D "0S,0P,2000F,30000R" > $B/ram.log
grep "into RAM\|download done\|RAM\|pl: end at\|pl: play" $B/ram.log
grep -q "pl: end at" $B/ram.log || { echo "FAIL: the RAM content did not play to its end"; exit 1; }
grep -q "no jump in a RAM stream" $B/ram.log || { echo "FAIL: a chapter jump in a RAM stream"; exit 1; }
grep -q "STUB RAM released" $B/ram.log || { echo "FAIL: the RAM not released"; exit 1; }
# nothing touches the card meanwhile: without a mark per block the box takes 15 min of it for a hang and panics
awk '/pl: play / {p = 1} p && /STUB LED stream/ {l++} p && /STUB LED (download|playing)/ {b = 1} END {exit !(l && !b)}' $B/ram.log || { echo "FAIL: a RAM stream shows as a download"; exit 1; }
awk '/=== progress marks/ {n = $NF} END {exit !(n >= 20)}' $B/ram.log || { echo "FAIL: a RAM stream shows no progress"; exit 1; }
[ -z "$(find $D/CONTENT -type f)" ] || { echo "FAIL: a file on the card"; find $D/CONTENT -type f; exit 1; }
echo "== player: a RAM stream slower than the playback: it pauses and goes on with two blocks, not after each"
rm -rf $D && mkdir -p $D/CONTENT/D4C3B2A1
CLOUD=ram:$TAF DLRATE=100 $B/player_test $D "0S,0P,60000R" > $B/ramslow.log
grep "RAM dry\|pl: end at" $B/ramslow.log
grep -q "pl: end at" $B/ramslow.log && grep -q "RAM dry" $B/ramslow.log || { echo "FAIL: the slow RAM stream did not play to its end"; exit 1; }
grep "RAM dry" $B/ramslow.log | grep -v "the last" | awk '{for (i = 1; i < NF; i++) if ($i == "with" && $(i + 1) < 8192) exit 1}' || { echo "FAIL: it went on with less than two blocks"; exit 1; }
echo "== player: slow download, read ahead into the lent memory, winding meanwhile"
rm -rf $D && mkdir -p $D/CONTENT/D4C3B2A1
CLOUD=dl:$TAF DLRATE=200 $B/player_test $D "0S,0P,2000F,3000B,40000R" > $B/readahead.log
grep "download done\|pl: jump\|pl: end at" $B/readahead.log
grep -q "pl: end at .* und 0, rd 0 ms, ra [1-9]" $B/readahead.log || { echo "FAIL: no reading ahead during the download"; exit 1; }
# teddyCloud extension: a fresh card with two figures; F the figure, E the event tag
F=D4C3B2A1500304E0; E=11223344500304E0; X=$B/xcard
xcard() { rm -rf $X && mkdir -p $X/CONTENT/D4C3B2A1 $X/CONTENT/C1C2C3C4 && cp "$TAF" $X/CONTENT/D4C3B2A1/500304E0 && cp "$TAF" $X/CONTENT/C1C2C3C4/500304E0; }
KEY="ext:\|stored position\|shuffle\|SOUND path\|SOUND fade\|SOUND ear\|feedback\|CHIME\|restart\|RECORD\|^---"
echo "== EXT F1 resume per tag (another figure in between)"
xcard; python3 $T/player/tbs.py $X profile $F resume=1
pt $X "0S,0P,5000R,0K,8000R,0P,12000R" | grep "$KEY\|start position"; python3 $T/player/tbs.py $X showstate
echo "== EXT F1 resume: with a low battery the position is stored during the playback"
xcard; python3 $T/player/tbs.py $X profile $F resume=1
pt $X "0S,0P,8000z" > /dev/null; python3 $T/player/tbs.py $X showstate | grep -q "position [1-9]" && { echo "FAIL: position stored without a low battery"; touch $B/player.failed; }
pt $X "0S,0P,5000w,8000z" > /dev/null; python3 $T/player/tbs.py $X showstate | tee $B/lowbat.log
grep -q "position [1-9]" $B/lowbat.log || { echo "FAIL: no position stored with a low battery"; touch $B/player.failed; }
echo "== EXT F2 shuffle and F6 speaker limit 4"
xcard; python3 $T/player/tbs.py $X profile $F shuffle=1 spk=4
pt $X "0S,0P,3000R,0P,6000F,8000B,80000R" | grep "$KEY\|limits 4"; python3 $T/player/tbs.py $X showstate
echo "== EXT F2 shuffle: a chapter after the file's last chapter is heard, the order ends the playback"
xcard; tail -c +4097 "$TAF" > $B/x.ogg && python3 tools/taftest/mktaf.py $B/x.ogg $X/CONTENT/D4C3B2A1/500304E0 0x00c0ffee 0,9,18,27
python3 $T/player/tbs.py $X profile $F shuffle=1 resume=1; python3 $T/player/tbs.py $X state $F 0x00c0ffee 0 0x178edd10 1 4 1
pt $X "0S,0P,60000R" | grep "shuffle\|pl: end at" | tee $B/shuffle.log
[ "$(grep -c "shuffle, chapter 3\|shuffle, chapter 1" $B/shuffle.log)" = 2 ] && grep -q "shuffle done" $B/shuffle.log || { echo "FAIL: shuffle order"; exit 1; }
[ "$(grep "shuffle, chapter 3" $B/shuffle.log | cut -c2-7)" != "$(grep "shuffle, chapter 1" $B/shuffle.log | cut -c2-7)" ] || { echo "FAIL: chapter 3 silent after the last chapter"; exit 1; }
echo "== EXT F4 event tag for the next figure (resume, shuffle on, sleep 20, slap lock), twice"
xcard; python3 $T/player/tbs.py $X event $E 1:0:0 2:1:0 3:0:20 10:0:0
for i in 1 2; do pt $X "0S,0Q,1000R,0P,3000R" | grep "written\|feedback"; python3 $T/player/tbs.py $X show $F; done
echo "== EXT F11 global tag: slap lock, volume (start 6) and LED level with the ears, combined"
xcard; python3 $T/player/tbs.py $X event $E 13:0:0 9:0:6 8:0:0
pt $X "0S,0Q,0U,0U,0U,0H,0L,0L,0H,0R" | grep "$KEY"; python3 $T/player/tbs.py $X show global
echo "== EXT F14 global tag: idle power-off 1440 min on the station, then back to 10 min on battery"
xcard; python3 $T/player/tbs.py $X global idlebat=30
python3 $T/player/tbs.py $X event $E 18:0:1440 17:0:0
pt $X "0S,0Q,1000R" | grep "written\|feedback"; python3 $T/player/tbs.py $X show global
IDLETIME=1 pt $X "0S,0Q,0r,1000R,0r" | grep "^--- remote" | tr '\n' ' ' | grep "> 1 .*> 0" || { echo "FAIL: a remote play and an event tag"; touch $B/player.failed; }
echo "== EXT F15 global tag until switch-off: slap and volume lock; a lasting volume unlock ends only its temporary value"
xcard; python3 $T/player/tbs.py $X event $E 13:1:0 15:1:0 temp=1; python3 $T/player/tbs.py $X event C1C2C3C4500304E0 15:2:0
pt $X "0S,0Q,0i,1000R,0K,0i,1000R,0i,0O,0i" > $B/f15.log; grep "written\|feedback\|status" $B/f15.log; python3 $T/player/tbs.py $X show global
[ "$(grep -c "GLOBAL.TBS written" $B/f15.log)" = 1 ] && [ "$(grep status $B/f15.log | awk '{print $NF}' | tr '\n' ' ')" = "5 1 1 1 " ] || { echo "FAIL: F15 temporary locks"; touch $B/player.failed; }
echo "== EXT F15 global files from the server: an unchanged lock keeps its temporary value, a changed one loses it"
xcard; python3 $T/player/tbs.py $X event $E 13:1:0 15:1:0 temp=1
rm -rf $B/g100 && python3 $T/player/tbs.py $B/g100 global led=1 stamp=1 && cp $B/g100/CFW/EXT/GLOBAL.TBS $B/g100a.tbs
python3 $T/player/tbs.py $B/g100 global led=1 vol=0 stamp=2 && cp $B/g100/CFW/EXT/GLOBAL.TBS $B/g100b.tbs
GLOBAL100=$B/g100a.tbs GLOBAL100B=$B/g100b.tbs pt $X "0S,0Q,1000R,0Y,0i,0y,0i" > $B/f15s.log; grep "server\|status" $B/f15s.log
[ "$(grep status $B/f15s.log | awk '{print $NF}' | tr '\n' ' ')" = "5 1 " ] || { echo "FAIL: F15 temporary values and stored global files"; touch $B/player.failed; }
echo "== EXT F15 global tag with a one-time sleep timer of 1 min for the next figure; profile unchanged; 70 s later: none"
xcard; python3 $T/player/tbs.py $X event $E 19:0:1
IDLETIME=1 pt $X "0S,0Q,1000R,0P,70000R" > $B/f15t.log; grep "written\|feedback\|sleep\|power-off" $B/f15t.log; python3 $T/player/tbs.py $X show $F
grep -q "sleep timer 1 min (once)" $B/f15t.log && ! grep -q "written" $B/f15t.log || { echo "FAIL: F15 one-time timer"; touch $B/player.failed; }
IDLETIME=1 pt $X "0S,0Q,1000R,71000P,80000R" > $B/f15u.log
! grep -q "sleep timer" $B/f15u.log || { echo "FAIL: F15 one-time timer after 70 s"; touch $B/player.failed; }
echo "== EXT F4 values set with the ears for the next figure (5, 6), F5 restart gesture"
xcard; python3 $T/player/tbs.py $X event $E 5:0:12 6:0:2
pt $X "0S,0Q,0U,0U,0H,0L,0R,0P,2000T,5000R" | grep "$KEY"; python3 $T/player/tbs.py $X show $F
echo "== EXT F3 sleep timer 1 min: ear step in the fade, removal and replacement, power-off"
xcard; python3 $T/player/tbs.py $X profile $F sleep=1
IDLETIME=1 FADELOG=1 pt $X "0S,0P,10000U,30000U,35000G,40000R,50000P,90000R" | grep "$KEY\|sleep\|power-off\|kept" | awk 'NR % 4 == 1 || !/fade/'
echo "== EXT F3 time up during playback: stop as on removal, power-off"
IDLETIME=1 pt $X "0S,0P,50000R,60000P" | grep "sleep\|power-off\|EVENT 1[23]\|stopped"
echo "== EXT F9 both ears during playback with a sleep timer: stop, timer ends, power-off; global 0x07 = 0: nothing"
xcard; python3 $T/player/tbs.py $X profile $F sleep=1
IDLETIME=1 pt $X "0S,0P,5000O,6000R,7000P" | grep "$KEY\|sleep\|power-off\|both\|EVENT\|^--- place"
python3 $T/player/tbs.py $X global ears=0
pt $X "0S,0P,5000O,8000R" | grep "power-off\|both\|EVENT\|^---"
echo "== EXT F16 global resume: no server, server answer, no answer, download up to the position"
xcard; python3 $T/player/tbs.py $X profile $F gres=1
IDLETIME=1 pt $X "0S,0P,40000R" > $B/g1.log
grep -q "pl: position -2 after 20000 ms" $B/g1.log || { echo "FAIL: no 20 s wait without a server"; exit 1; }
python3 $T/player/tbs.py $X showstate | grep -q "flags 2 base 0 listened 12" || { echo "FAIL: position not kept as unreported"; exit 1; }
rm -rf $B/xcard1 $B/xcard2 && cp -r $X $B/xcard1 && cp -r $X $B/xcard2
IDLETIME=1 pt $B/xcard1 "0S,0h,0i,0i" > $B/g1b.log
grep -q "function 32263" $B/g1b.log && python3 $T/player/tbs.py $B/xcard1 showstate | grep -q "flags 0 base 0 listened 12" || { echo "FAIL: unreported position not sent after the hello without a placement"; exit 1; }
IDLETIME=1 pt $B/xcard2 "0S,0K,1000h,20000R" > $B/g1f.log
[ "$(grep -o "function 32263\|end of stream\|^--- remove" $B/g1f.log | tr '\n' ' ')" = "function 32263 end of stream function 32263 --- remove " ] && python3 $T/player/tbs.py $B/xcard2 showstate | grep -q "flags 0 base 0 listened 12" || { echo "FAIL: unreported position not sent during another playback, or sent twice"; exit 1; }
SYNC_ENDED=1 IDLETIME=1 pt $B/xcard1 "0S,0P,5000R" > $B/g1c.log
grep -q "pl: position -2 after 0 ms" $B/g1c.log || { echo "FAIL: waited for a server without the extension"; exit 1; }
IDLETIME=1 pt $B/xcard1 "0S,0e,0P,5000R" > $B/g1d.log
grep -q "pl: position -2 after 0 ms" $B/g1d.log || { echo "FAIL: waited after a failed log connection"; exit 1; }
LOG_PENDING=1 IDLETIME=1 pt $B/xcard1 "0S,0e,0P,1500h,1800k,5000R" > $B/g1e.log
grep -q "pl: position 1 after 1[89][0-9][0-9] ms" $B/g1e.log || { echo "FAIL: no wait for the log connection still to open"; exit 1; }
GRES_AID=00c0ffee GRES_POS=20 IDLETIME=1 pt $X "0S,0h,0P,300a,3300R" > $B/g2.log
grep "function 3226[34]\|position\|stored position" $B/g2.log
[ "$(grep -o "function 3226[34]" $B/g2.log | tr '\n' ' ')" = "function 32263 function 32264 function 32263 " ] || { echo "FAIL: late report, query, report"; exit 1; }
grep -q "stored position, block 20" $B/g2.log && python3 $T/player/tbs.py $X showstate | grep -q "flags 0 base 7 listened 3" || { echo "FAIL: server position not taken"; exit 1; }
IDLETIME=1 pt $X "0S,0h,0P,8000R" > $B/g3.log
grep -q "pl: position -1 after 30[0-9][0-9] ms" $B/g3.log && grep -q "stored position, block 26" $B/g3.log || { echo "FAIL: no answer: 3 s, local position"; exit 1; }
# the reading was at block 29 at the removal: the figure goes on a little before what was heard last
grep -q "pl: removed at 118784" $B/g2.log || { echo "FAIL: the removal of the test before is elsewhere"; exit 1; }
rm -f $X/CONTENT/D4C3B2A1/500304E0; python3 $T/player/tbs.py $X state $F 0x00c0ffee 25 0 0 0 0
CLOUD=dl:$TAF DLRATE=200 IDLETIME=1 pt $X "0S,0P,90000R" > $B/g4.log
grep -q "pl: jump 8192 -> 102400" $B/g4.log || { echo "FAIL: not resumed after downloading up to the position"; exit 1; }
echo "== EXT F16 global resume for all figures: a new figure without a profile asks and goes on during its download; its own value comes first"
for v in all own; do
    rm -rf $B/gcard.$v && mkdir -p $B/gcard.$v/CONTENT/D4C3B2A1
    python3 $T/player/tbs.py $B/gcard.$v global gres=1
done
python3 $T/player/tbs.py $B/gcard.own profile $F gres=0
for v in all own; do
    CLOUD=dl:$TAF DLRATE=200 GRES_AID=00c0ffee GRES_POS=25 IDLETIME=1 pt $B/gcard.$v "0S,0h,0P,300a,60000R" > $B/g5.$v.log
done
grep -q "function 32264" $B/g5.all.log && grep -q "pl: jump 8192 -> 102400" $B/g5.all.log && grep -q "downloading" $B/g5.all.log || { echo "FAIL: a new figure did not go on at the server's position"; exit 1; }
python3 $T/player/tbs.py $B/gcard.all showstate | grep -q "base 7" || { echo "FAIL: the position of a new figure is not kept for the other boxes"; exit 1; }
grep -q "function 32264\|pl: jump" $B/g5.own.log && { echo "FAIL: the figure's own value does not come first"; exit 1; }
echo "== player: a figure removed soon after it went on does not wind back, a chapter begun stays"
xcard; python3 $T/player/tbs.py $X profile $F resume=1; python3 $T/player/tbs.py $X state $F 0x00c0ffee 20 0 0 0 0
pt $X "0S,0P,400R" > $B/back1.log
python3 $T/player/tbs.py $X showstate | tee $B/back1.state
grep -qE "position 2[0-9]( |$)" $B/back1.state || { echo "FAIL: wound back before the start position"; exit 1; }
xcard; python3 $T/player/tbs.py $X profile $F resume=1
pt $X "0S,0P,2000F,2300R" > $B/back2.log
grep "pl: jump\|pl: removed" $B/back2.log; python3 $T/player/tbs.py $X showstate | tee $B/back2.state
J=$(grep "pl: jump" $B/back2.log | tail -1 | awk '{print $NF / 4096}')
awk -v j="$J" '{for (i = 1; i < NF; i++) if ($i == "position" && $(i + 1) + 0 >= j + 0 && j > 5) ok = 1} END {exit !ok}' $B/back2.state || { echo "FAIL: back into the chapter before"; exit 1; }
echo "== EXT F12 player API: status, pause, chapter in the pause, continue, volume, stop, remote play"
xcard; python3 $T/player/tbs.py $X profile C1C2C3C4500304E0 spk=10
IDLETIME=1 pt $X "0S,0P,2000i,3000p,4000i,5000n,7000p,8000c,9000v,10000s,11000i,12000r,13000R,14000r,16000i,18000P,20000i" | grep "status\|remote\|pause\|^--- place\|EVENT 1[13]"
echo "== EXT F12: remote play while a figure stands on the box: it plays; taking the figure off changes nothing, placed again it takes over"
xcard
fig() { # name, script, the states expected one after the other (state and first UID byte)
    IDLETIME=1 pt $X "$2" > $B/fig.$1.log
    got=$(awk '/^--- status/ {printf "%s%s ", $4, substr($6, 1, 2)}' $B/fig.$1.log)
    echo "$1: $got"
    [ "$got" = "$3 " ] || { echo "FAIL: $1, expected $3"; touch $B/player.failed; }
}
fig standing "0S,0P,2000i,2500s,3000i,3500r,5000i,6000R,7000i" "2D4 1D4 2C1 2C1"
fig again "0S,0P,2500s,3500r,5000R,6000P,7000i" "2D4"
fig again-at-once "0S,0P,2500s,3500r,5000R,5000P,7000i" "2D4"
fig other "0S,0K,2500s,3500r,5000P,7000i" "2D4"
fig stop "0S,0P,2500s,3500r,5000s,5500i,6000R,6500i" "1D4 000"
fig prompt "0S,0P,2500s,3500r,5000X,9000i" "1D4"
fig busy "0S,0P,2000r,3000i" "2D4"
echo "== low battery during a remote play: a tone, the prompt waits for the end of the music; the empty battery does not wait"
low() { # name, script, the tones, prompts and states expected
    IDLETIME=1 pt $X "$2" > $B/low.$1.log
    got=$(sed -n '/^--- low battery/,$p' $B/low.$1.log | awk '/^--- status/ {printf "%s%s ", $4, substr($6, 1, 2)} /CHIME 0$/ {printf "tone "} /pl: (sound )?prompt [0-9]/ {sub(/.*prompt /, ""); printf "p%d%s ", $1, /dropped/ ? "-" : ""} /^--- remote (stop|play)/ {printf "%s%s ", $3, $5}')
    echo "$1: $got"
    [ "$got" = "$3 " ] || { echo "FAIL: $1, expected $3"; touch $B/player.failed; }
}
xcard
low held "0S,0r,2000l,4000i,6000i,8000s,12000i,40000i" "tone 2C1 2C1 stop0 000 p3 000"
low next-track "0S,0r,2000l,3000s,5000r,7000i,20000i,50000i" "tone stop0 play0 2C1 000 p3 000"
low empty "0S,0r,2000l,4000C,9000i" "tone p3 p9 000"
low charged "0S,0r,2000l,3000g,4000s,30000i" "tone stop0 p3- 000"
low figure "0S,0P,2000l,9000i" "p3 2D4"
low figure-placed "0S,0r,2000l,4000P,9000i" "tone p3 2D4"
echo "== low battery during a RAM stream of a remote play: a break for the prompt, then the stream goes on where it was"
ONE=$B/onechapter.taf; python3 $T/player/onechapter.py "$TAF" $ONE
brk() { # name, script, the prompts, states and ends expected
    rm -rf $D && mkdir -p $D/CONTENT/00000000 && cp $ONE $D/CONTENT/00000000/00000003 && cp $ONE $D/CONTENT/00000000/00000009
    IDLETIME=1 DLRATE=2000 CLOUD=ram:${4:-$ONE} pt $D "$2" $B/brk.$1.pcm > $B/brk.$1.log
    got=$(sed -n '/^--- low battery/,$p' $B/brk.$1.log | awk '/^--- status/ {printf "%s%s ", $4, substr($6, 1, 2)} /CHIME 0$/ {printf "tone "} /EVENT 1[123]$/ {printf "ev%s ", $NF} /pl: sound prompt [0-9]/ {printf "p%d ", $NF} /pl: [a-z-]+ at [0-9]/ {sub(/.*pl: /, ""); printf "%s ", $1} /^--- remote (stop|play|pause|continue)/ {printf "%s%s ", $3, $5}')
    echo "$1: $got"
    [ "$got" = "$3 " ] || { echo "FAIL: $1, expected $3"; touch $B/player.failed; }
}
IDLETIME=1 DLRATE=2000 CLOUD=ram:$ONE $B/player_test $B/bcard0 "0S,0r,100000i" $B/brk.ref.pcm > /dev/null
brk goes-on "0S,0r,2000l,4000i,20000i,100000i" "break p3 2C1 end 2C1 end 000"
python3 - $B/brk.ref.pcm $B/brk.goes-on.pcm << 'PY' || { echo "FAIL: the sound around the break"; touch $B/player.failed; }
import array, sys
ref, got = (array.array("h", open(f, "rb").read()) for f in sys.argv[1:])
assert len(got) == 2 * len(ref), "the prompt and all of the content"
cut = next(i for i in range(len(ref)) if got[i] != ref[i])
cut -= cut % 640  # whole packets of 20 ms, stereo at 16 kHz
start = min(range(max(cut - 6400, 0), cut + 641, 640), key=lambda c: sum(abs(got[c + i] - ref[i]) for i in range(0, 64000, 7)))
rest = got[start + len(ref):]
assert len(rest) == len(ref) - start
off = max(abs(a - b) for a, b in zip(rest[32000:], ref[start + 32000:]))
print("break after %d ms, the rest differs by %d at most after 1 s" % (start / 32, off))
assert 1900 <= start / 32 <= 2700 and off < 200
PY
brk stop "0S,0r,2000l,4000s,20000i" "break p3 stop0 end ev13 remote 000"
brk figure "0S,0r,2000l,4000P,20000i" "break p3 end ev13 placed ev11 ev12 2D4 end"
brk empty "0S,0r,2000l,4000C,40000i" "break p3 end prompt p9 end 000"
brk several-chapters "0S,0r,2000l,4000i,60000i" "tone 2C1 end p3 end 000" $TAF
rm -rf $B/ccard && mkdir -p $B/ccard/CONTENT/D4C3B2A1 && cp "$TAF" $B/ccard/CONTENT/D4C3B2A1/500304E0
gcc $SAN $DEF -I$T/cloud/inc -Itests/host/inc -Isrc -Isrc/cc3200 -o $B/cloud_test $T/cloud/harness.c src/cc3200/flashfs.c src/sdfiles.c src/taf.c src/clock.c
echo "== cloud"
# the exit code counts: a pipe into grep alone would hide failures
st=0; $B/cloud_test $B/ccard "$TAF" > $B/cloud.log || st=$?
grep "^T\|ok:\|FAIL\|failure" $B/cloud.log
[ $st = 0 ] || { echo "FAIL: cloud test ($st)"; exit 1; }
rm -rf $B/ecard && mkdir -p $B/ecard/CONTENT/D4C3B2A1 && cp "$TAF" $B/ecard/CONTENT/D4C3B2A1/500304E0
gcc $SAN $DEF -DCFW_ESP32=1 -DCFW_RAM_STREAM=1 -I$T/cloud/inc -Itests/host/inc -Isrc -Isrc/cc3200 -o $B/cloud_esp32_test $T/cloud/harness.c src/cc3200/flashfs.c src/sdfiles.c src/taf.c src/clock.c
echo "== cloud, ESP32 box"
st=0; $B/cloud_esp32_test $B/ecard "$TAF" > $B/cloud_esp32.log || st=$?
grep "^E\|ok:\|FAIL\|failure" $B/cloud_esp32.log
[ $st = 0 ] || { echo "FAIL: cloud test ESP32 ($st)"; exit 1; }
rm -rf $B/ccard && mkdir -p $B/ccard/CONTENT/D4C3B2A1 && cp "$TAF" $B/ccard/CONTENT/D4C3B2A1/500304E0
gcc $SAN $DEF -DCFW_RAM_STREAM=1 -I$T/cloud/inc -Itests/host/inc -Isrc -Isrc/cc3200 -o $B/cloud_ram_test $T/cloud/harness.c src/cc3200/flashfs.c src/sdfiles.c src/taf.c src/clock.c
echo "== cloud, CC3200 box with RAM streams"
st=0; $B/cloud_ram_test $B/ccard "$TAF" > $B/cloud_ram.log || st=$?
grep "^E\|ok:\|FAIL\|failure" $B/cloud_ram.log | sed -n '/^E/,$p'
[ $st = 0 ] || { echo "FAIL: cloud test CC3200 with RAM streams ($st)"; exit 1; }
gcc $SAN $DEF -I$T/rtnl -I$T/cloud/inc -Itests/host/inc -Isrc -Isrc/cc3200 -o $B/rtnl_test $T/rtnl/harness.c
echo "== rtnl stream (frames)"
$B/rtnl_test | od -An -tx1 | head -4
[ ! -e $B/player.failed ] || { echo "FAIL: a player run failed"; exit 1; }
