# Tekken 3 NEAT (experimental, offline PlayStation Arcade and VS)

The optional NEAT mod uses the existing fight simulator. Original modes, arcade-only conversion,
netplay and the original CPU are not replaced. The mod is enabled only by explicit NEAT launch options, including the real PlayStation Arcade mode.
No game data or trained population is included.

## Windows installation

Download or clone the complete [main branch](https://github.com/MattKoRn/Tekken3Remake/tree/main),
extract it to a permanent folder, put your own PlayStation disc image under your Windows Documents folder in `Tekken3`, and double-click `Setup.bat`. The installer checks Python,
creates a local virtual environment, installs the converter dependencies, checks Godot 4.7,
tries to install missing dependencies via Windows Package Manager (winget), and automatically searches the Windows Documents/Tekken3 folder (including subfolders and redirected Documents) for your PlayStation disc image. CUE sheets take priority over raw tracks; then CHD/ISO and BIN/ECM. Known Tekken 3 names and Rev.1 filenames are preferred. The converter verifies the selected disc; unsupported or missing images produce an actionable error. FFmpeg is attempted but the converter can fall back for
uncompressed media. CHD requires chdman on PATH. Extract compressed archives first; a MAME arcade-only ZIP cannot run this PlayStation-specific mod.
If winget does not supply Godot 4.7, provide the path to a standard Godot 4.7 executable.
The installer converts the disc, imports the Godot project, and creates four desktop shortcuts, then launches autonomous Arcade:

- Tekken 3 Remake: the original game.
- Tekken 3 NEAT: autonomous Arcade runs with random fighters and adaptive original COM.
- Tekken 3 NEAT Champion Challenge: human player 1 versus the NEAT champion, adaptive difficulty.
- Tekken 3 NEAT Training: original CPU on player 1 versus the evolving population on player 2,
  automatically starting the next match. Close the window to stop.

Do not move or delete the installation folder without rerunning setup. No administrator
access is requested by the scripts themselves; package installers may prompt for elevation.
Keep your converted game assets private. Do not run multiple NEAT instances concurrently:
they share the same checkpoint. Running Setup.bat again reconverts assets and refreshes shortcuts.
It does not automatically download updates; pull main or extract a new source copy first.

## Manual launch

After the normal conversion and import:

```sh
godot --path remake -- --neat-arcade
```

### Autonomous Arcade

The NEAT network controls player 1 through the actual Arcade menu, character select and ten-stage ladder. Each new run selects a random fighter from the unlocked roster (all available in this isolated training session), avoiding the previous pick where possible. One fighter stays for the whole run. It continues twice per lost stage, then allows Game Over and starts a new run. The original ladder chooses opponents and retains its Ogre/True Ogre sequence. It skips non-combat screens where normal Start is accepted. The original memory card is not read or written; the NEAT population and curriculum are saved independently.

The original COM's difficulty group (0–2) and level (0–9) are set before round initialization based on a persistent curriculum and a small later-stage bonus. The curriculum starts low, or uses a bounded estimate from an existing champion's fitness, then rises with recent wins and falls with losses. Each completed match evaluates the current genome and advances the population; no extra evaluation is counted for Ogre's transformation. The checkpoint remains compatible with older VS populations. Scores across characters, stages and COM difficulties are not directly comparable; balanced evaluation is future work. Close the window to stop. Do not run concurrent NEAT sessions; they share a checkpoint.

### Original VS training and champion challenge

```sh
godot --path remake -- --fight --neat-train
godot --path remake -- --fight --neat
godot --path remake -- --fight --neat-train --speed=4 --quit-after-match
```

`--chars=0,1`, `--stage=0`, `--seed=123` and the fight scene's normal arguments work.
Training uses a finite 40-second round timer, and the same original-CPU seed for each genome
within a generation by default. An explicit seed fixes it across generations. Use `--neat-fresh`
to ignore checkpoints and disable saves for an experimental session. F3 toggles the status.
Training is rendered rather than headless-batched; speed depends on the system.

## Evolution and scoring

24 genomes per generation, 9 inputs (including bias), 13 discrete physical-pad actions.
The network is feed-forward: connections have historical innovation IDs; structural mutation
adds connections or splits an existing one into a hidden neuron. Weight mutation, enable/disable,
compatibility grouping, shared fitness, crossover and one elite are implemented. A champion is
preserved independently of the active population. This is a compact NEAT variant, not a
bit-for-bit implementation of a particular NEAT library. It has no recurrent edges or
multi-opponent tournament evaluation yet.

Inputs describe normalized health and spacing plus attacking, reacting and airborne flags.
Actions include neutral, relative movement, face buttons and several directional/combined
attacks. A repeated held attack is released periodically to allow a new press.

Fitness uses normalized actual health damage (+100 per full bar dealt, -75 per full bar lost),
a small bonus for closely spaced consecutive hits (not a verified combo counter),
guard events, approaching from long range, a small capped survival reward and an idle penalty.
Round advantage (+35 per net round win) and match outcome (+100 win, -60 loss) dominate.
The policy observes active combat only; intros, replays, round resets and incomplete matches
do not earn a completed evaluation. One match per genome is the initial evaluation budget.
Training scores can be noisy, especially when characters or stages change.

Adaptive play does not evolve or change the champion. A smoothed player win estimate adjusts
the reaction interval (2–12 frames) and random action probability (2–40%) between completed
matches, with a bounded adjustment. Before training produces a champion, an unevaluated
initial genome is used instead. This does not guarantee a strong or balanced opponent.

## Persistent memory

A versioned, object-free Godot binary checkpoint `user://neat_population.dat` contains population,
innovations, topology ranks, champion, generation, cursor, random state and adaptive difficulty.
It is written after completed matches via a temporary file; the previous valid checkpoint is
retained as `.bak`. Invalid/missing primary data attempts backup recovery. On Windows the
default user data folder is `%APPDATA%\Godot\app_userdata\Tekken 3 Remake\`.
To reset permanently, close the game and move both checkpoint files away. To resume, relaunch
training. A closed or reset unfinished match is evaluated again from its beginning.

## Validation

With Godot 4.7 installed and scripts imported:

```sh
godot --headless --path remake --script res://tests/neat_smoke.gd
godot --path remake -- --fight --neat-train --quit-after-match --speed=4
godot --path remake -- --fight --neat
```

The standalone smoke test checks seeded inference, topology evolution, champion retention,
bounded outputs, checkpoint serialization, invalid-state rejection and deterministic resume.
Manual checks: verify one completed match advances the genome, restart and verify persistence,
play matches and check difficulty changes, then launch the original game and confirm its normal
modes still work. Run the existing quick tests for regression coverage.
