#!/bin/sh
# Netplay end to end on one machine: two headless games, one hosting on localhost and one joining
# it, play from the same pad script (each its own player's column) for FRAMES session frames: the
# session starts at the main menu, the host chooses GAME there, and both play it with random pads.
# Then their session logs (NetLog) are compared: one configuration, the same pads of both
# players on every frame, the same state digest at every checkpoint. The host's delay must be the
# one its handshake's round trip asks for (NetSession.auto_delay, less rollback's reduction), and
# each side's connection statistics are shown (round trips in the session against the handshake's,
# and the margin). Last the host's log is played again offline (`--net-replay`), which must
# reproduce every checkpoint.
#
#   tools/remake/net_smoke.sh
#
# MODE rollback (default: both sides predict, and each sends LAG late so that predictions fail and
# are corrected; the games' logs must count rollbacks), uneven (the host predicts 4 frames, the
# client none, as a fast machine against a slow phone: the client plays the confirmed frames alone,
# the host corrects for both) or lockstep. LAG (default 40,0.05 in rollback and uneven: 40 ms and
# 5 % of the input packets lost, `--net-lag`; none in lockstep unless given), GAME (vs, team or
# ball: the mode the host chooses), FRAMES (1800), PORT (31399), OUT (a new temporary folder: the
# logs, pad script and the games' output), GODOT as for run_tests.sh. Needs a converted game
# (remake/imported). The games run with `--fresh`: they read and write no memory card nor
# netplay's session costs, and change no setting (`--net-rollback` holds for the session only);
# `--unlock` opens every mode in the menu, in memory only.
set -eu

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
PROJECT="$ROOT/remake"
if [ -z "${GODOT:-}" ]; then
	if [ -x /Applications/Godot.app/Contents/MacOS/Godot ]; then
		GODOT=/Applications/Godot.app/Contents/MacOS/Godot
	else
		GODOT=godot
	fi
fi
FRAMES=${FRAMES:-1800}
MODE=${MODE:-rollback}
GAME=${GAME:-vs}
HOST_OPTIONS=""
CLIENT_OPTIONS=""
case "$MODE" in
	rollback) NET_OPTIONS="--net-rollback=on --net-lag=${LAG:-40,0.05}" ;;
	uneven)
		NET_OPTIONS="--net-rollback=on --net-lag=${LAG:-40,0.05}"
		HOST_OPTIONS="--net-prediction=4"
		CLIENT_OPTIONS="--net-prediction=0"
		;;
	lockstep) NET_OPTIONS="--net-rollback=off${LAG:+ --net-lag=$LAG}" ;;
	*) echo "net_smoke: MODE is rollback, uneven or lockstep" >&2; exit 2 ;;
esac
case "$GAME" in
	vs | team | ball) ;;
	*) echo "net_smoke: GAME is vs, team or ball" >&2; exit 2 ;;
esac
PORT=${PORT:-31399}
OUT=${OUT:-$(mktemp -d "${TMPDIR:-/tmp}/net_smoke.XXXXXX")}
mkdir -p "$OUT"

if [ ! -f "$PROJECT/imported/manifest.json" ]; then
	echo "net_smoke: no converted game in $PROJECT/imported" >&2
	exit 2
fi

# The pad script: each line holds both players' words for a few frames. The host waits for the main
# menu, moves its cursor down to GAME's entry (every mode unlocked, the cursor on the first) and
# chooses it with Cross; then random words with no Start or Select (no pause, no soft reset by
# chance), so the players pick their fighters and fight.
python3 - "$OUT/pads.txt" "$FRAMES" "$GAME" <<'EOF'
import random
import sys

path, frames, game = sys.argv[1], int(sys.argv[2]), sys.argv[3]
# The main menu's entries down to each mode: ARCADE, VS, TEAM BATTLE, TIME ATTACK, SURVIVAL, TEKKEN BALL.
DOWNS = {"vs": 1, "team": 2, "ball": 5}
DOWN, CROSS = 0x4000, 0x40
rng = random.Random(7)
mask = 0xFFFF & ~(0x800 | 0x100)
with open(path, "w") as f:
	menu = [(60, 0, 0)] + [(2, DOWN, 0), (10, 0, 0)] * DOWNS[game] + [(2, CROSS, 0), (30, 0, 0)]
	for line in menu:
		f.write("%d %x %x\n" % line)
	total = sum(steps for steps, _, _ in menu)
	while total < frames * 2:
		steps = rng.randint(1, 8)
		f.write("%d %x %x\n" % (steps, rng.getrandbits(16) & mask, rng.getrandbits(16) & mask))
		total += steps
EOF

run() {
	# shellcheck disable=SC2086
	"$GODOT" --headless --path "$PROJECT" -- --fresh --unlock --net-frames="$FRAMES" --pads="$OUT/pads.txt" $NET_OPTIONS "$@"
}

# shellcheck disable=SC2086
run --host="$PORT" --net-log="$OUT/host.bin" $HOST_OPTIONS >"$OUT/host.out" 2>&1 &
HOST=$!
sleep 1
# shellcheck disable=SC2086
run --join="127.0.0.1:$PORT" --net-log="$OUT/client.bin" $CLIENT_OPTIONS >"$OUT/client.out" 2>&1 &
CLIENT=$!
status=0
wait "$HOST" || status=$?
wait "$CLIENT" || status=$?
if [ "$status" != 0 ]; then
	echo "net_smoke: a game failed (exit $status); see $OUT/host.out and $OUT/client.out" >&2
	exit 1
fi

python3 - "$OUT/host.bin" "$OUT/client.bin" "$FRAMES" "$MODE" "$OUT/host.out" "$OUT/client.out" <<'EOF'
import math
import re
import struct
import sys

LOG_VERSION = 4
FRAME_MS = 1000.0 / 60.0
MAX_DELAY = 8
ROLLBACK_COVER = 4


def auto_delay(rtt, jitter):
	"""NetSession.auto_delay: half the round trip and its jitter (a frame at least), plus one."""
	return max(1, min(MAX_DELAY, math.ceil((rtt * 0.5 + max(jitter, FRAME_MS)) / FRAME_MS) + 1))

END_REASONS = ["NONE", "NORMAL", "QUIT", "LOST", "DESYNC", "INCOMPATIBLE", "PROTOCOL", "FAILED"]


def read_log(path):
	data = open(path, "rb").read()
	at = 0

	def take(fmt):
		nonlocal at
		values = struct.unpack_from("<" + fmt, data, at)
		at += struct.calcsize("<" + fmt)
		return values

	def blob():
		(size,) = take("I")
		return take("%ds" % size)[0]

	magic, version, protocol = take("IHH")
	if magic != 0x4C4E3354:
		sys.exit("net_smoke: %s is no session log" % path)
	if version != LOG_VERSION:
		sys.exit("net_smoke: %s is a session log of version %d, not %d" % (path, version, LOG_VERSION))
	log = {"source": blob(), "sim": blob(), "code": blob()}
	log["seed"], log["rules"], log["english"] = take("IIB")
	log["progress"] = blob()
	log["local"], log["delay"], log["rollback"] = take("BBB")
	(frames,) = take("I")
	log["pads"] = take("%dI" % (frames * 2))
	(count,) = take("I")
	pairs = take("%dq" % (count * 2))
	log["checkpoints"] = dict(zip(pairs[0::2], pairs[1::2]))
	(log["end"],) = take("B")
	log["detail"] = blob().decode("utf-8", "replace")
	return log


host, client, frames, mode = read_log(sys.argv[1]), read_log(sys.argv[2]), int(sys.argv[3]), sys.argv[4]
problems = []
for key in ["source", "sim", "code", "seed", "rules", "english", "progress", "delay", "rollback"]:
	if host[key] != client[key]:
		problems.append("the sides' %s differ" % key)
if (host["local"], client["local"]) != (0, 1):
	problems.append("the sides are players %d and %d" % (host["local"] + 1, client["local"] + 1))
common = min(len(host["pads"]), len(client["pads"])) // 2
for name, log in [("host", host), ("client", client)]:
	print("net_smoke: %s: %d frames, %d checkpoints, end %s %s" % (name, len(log["pads"]) // 2,
		len(log["checkpoints"]), END_REASONS[log["end"]], log["detail"]))
	if len(log["pads"]) // 2 < frames - 2 * host["delay"]:
		problems.append("the %s played %d frames of %d" % (name, len(log["pads"]) // 2, frames))
for f in range(common):
	if host["pads"][2 * f:2 * f + 2] != client["pads"][2 * f:2 * f + 2]:
		problems.append("the pads differ at frame %d" % f)
		break
shared = sorted(set(host["checkpoints"]) & set(client["checkpoints"]))
for f in shared:
	if host["checkpoints"][f] != client["checkpoints"][f]:
		problems.append("the state digests differ at frame %d" % f)
		break
if not shared:
	problems.append("no checkpoint in common")
if host["rollback"] != (mode != "lockstep"):
	problems.append("the session was %s, not %s" % ("rollback" if host["rollback"] else "lockstep", mode))
# Each game logs its session's statistics as it quits (NetRollback.summary).
rollbacks = {}
for name, path in [("host", sys.argv[5]), ("client", sys.argv[6])]:
	found = re.search(r"netplay: (.*), (\d+) frames, (\d+) rollbacks \(deepest (\d+)\), (\d+) drifts, .*, "
		r"(\d+) stalls \((\d+) ticks\), (\d+) ticks left out; fights: (\d+) steps", open(path).read())
	if not found:
		problems.append("the %s logged no session statistics" % name)
		continue
	print("net_smoke: %s: %s, %s rollbacks (deepest %s), %s drifts, %s stalls (%s ticks), %s ticks left out" % (
		name, found[1], found[3], found[4], found[5], found[6], found[7], found[8]))
	rollbacks[name] = (found[1], int(found[3]))
	if int(found[5]) != 0:
		problems.append("the %s's live flow drifted" % name)
	if int(found[9]) == 0:
		problems.append("the %s never fought (the main menu's choice missed the mode?)" % name)
	link = re.search(r"netplay: link: (.*)", open(path).read())
	if link:
		print("net_smoke: %s: %s" % (name, link[1]))
	else:
		problems.append("the %s logged no connection statistics" % name)
# The host's delay from its handshake (NetSession._send_start's line).
start = re.search(r"netplay: start, round trip (\d+) ms ± (\d+), delay (\d+), (?:rollback \(prediction (\d+) and (\d+)|lockstep)",
	open(sys.argv[5]).read())
if not start:
	problems.append("the host logged no start")
else:
	reduction = 0
	if start[4] is not None:
		reduction = (min(int(start[4]), ROLLBACK_COVER) + min(int(start[5]), ROLLBACK_COVER)) // 2
	expected = max(auto_delay(int(start[1]), int(start[2])) - reduction, 1)
	if int(start[3]) != expected:
		problems.append("the host's delay %s is not %d (round trip %s ms ± %s, %d less for rollback)" % (start[3],
			expected, start[1], start[2], reduction))
if mode == "rollback" and len(rollbacks) == 2 and sum(n for _, n in rollbacks.values()) == 0:
	problems.append("no rollback on either side (LAG too small?)")
if mode == "uneven" and len(rollbacks) == 2:
	if not rollbacks["host"][0].startswith("rollback") or rollbacks["host"][1] == 0:
		problems.append("the host did not correct (%s, %d rollbacks)" % rollbacks["host"])
	if rollbacks["client"] != ("lockstep", 0):
		problems.append("the client predicted (%s, %d rollbacks)" % rollbacks["client"])
print("net_smoke: %s, delay %d, %d frames and %d checkpoints compared" % (mode, host["delay"], common, len(shared)))
if problems:
	sys.exit("net_smoke: " + "; ".join(problems))
EOF

"$GODOT" --headless --path "$PROJECT" -- --fresh --net-replay="$OUT/host.bin" >"$OUT/replay.out" 2>&1 || true
if ! grep -q "every checkpoint matched" "$OUT/replay.out"; then
	echo "net_smoke: the host's log does not replay; see $OUT/replay.out" >&2
	exit 1
fi
echo "net_smoke: ok ($OUT)"
