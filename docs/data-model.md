# How the results database is organized

Plain-English guide to `supabase/migrations/0001_initial_schema.sql`.

## The building blocks

| Table | One row per | Notes |
| --- | --- | --- |
| `leagues` | League | Name and tournament director |
| `seasons` | Season | Starts with 2026-2027 |
| `divisions` | Division | One locked list for every league (OM, M45 Pro, U15 Boys...) |
| `hitters` | Person | Public: name and hometown. The app creates the ID. |
| `hitter_private` | Person | Private: Baseline member key (email or phone) and contact details |
| `hitter_aliases` | Name spelling | Remembers that "Mike R." is Mike Rodriguez once staff confirm it |
| `events` | Event | League, date, venue, ULD or XLD, major or not, which workbook holds its results |
| `entries` | Hitter in a division at an event | One hitter can enter several divisions |
| `rounds` | Round | Qualifying, playdown or final |
| `sets` | Set | Longest ball in yards, or OB. Included or purchased. |
| `results` | Finish | Division rank, points, winner |
| `payouts` | Pro money | Private |

## Sets

- A set is six balls. Only the longest ball is measured.
- **OB** means all six balls were out of the grid. It's stored as OB, never as 0.
- A set that wasn't hit has no row at all.
- A distance of 0, or over 600 yards, is rejected.

## XLD teams

| Table | One row per |
| --- | --- |
| `teams` | Team in a season |
| `team_rosters` | Hitter on a team at an event, with finalists marked |

`team_set_scores` adds up each team's finalists for every set and drops the worst result (an OB counts as 0). Nobody types team totals.

## Stats

`hitter_season_stats` builds each hitter's season numbers from their sets: sets hit, OB sets, OB set rate, best drive and average drive in play.

## Fan Zone

| Table | Holds |
| --- | --- |
| `fan_profiles` | A fan's display name, linked to their hitter record if they also compete |
| `pick_questions` / `pick_options` | Each event's questions and answer choices, including "The Field" |
| `picks` | Each fan's answer. Fans can only change a pick until the question locks. |
| `fan_groups` / `fan_group_members` | Private groups with invite codes |

## Staff tools

| Table | Holds |
| --- | --- |
| `flags` | Problems for staff: unmatched names, possible duplicates, broken sheets |
| `import_log` | Every sheet read and CSV upload, for troubleshooting |

## Who can see what

- Results, events, hitters' public profiles, teams and pick questions: anyone.
- A fan's own picks, profile and groups: that fan (and fellow group members for groups).
- Member contact details, money, flags and logs: only the app's server and staff tools.
