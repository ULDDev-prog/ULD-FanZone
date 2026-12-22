# ULD Fan Zone

The fan app and results database for Ultimate Long Drive (ULD) and the Xtreme Long Drive (XLD) indoor series.

## What it does

- **Fan Zone** (2027 season): a free, phone-first web app at `fanzone.ultimatelongdrive.com`. Fans make free picks on events, follow live leaderboards, and compete in private groups. No real money, no purchase necessary.
- **Results database**: every set of every ULD and XLD event, collected automatically from the TD league workbooks. This becomes ULD's master results record.
- **Broadcast graphics**: live score graphics for vMix at majors, fed from the same data.
- **Registration system** (live for the 2028 season): memberships, event registration, member checks and payments, built on the same database. It replaces Baseline.

## How data gets in

| Data | Source |
| --- | --- |
| Events | Events Calendar feed on ultimatelongdrive.com |
| Live sets and finals | TD league workbooks (Google Sheets), read every 1–2 minutes through a view-only service account |
| Members and rosters | Weekly CSV export from Baseline, uploaded in the admin screens |

TDs don't install anything. The app only reads their sheets.

## Services

| Service | Role |
| --- | --- |
| GitHub (this repository) | The code and its full history |
| Supabase | The database and fan logins |
| Vercel | Hosts the running app |

All accounts belong to ULD (development@ultimatelongdrive.com). Passwords and keys never go in this repository.

## Layout

```
docs/                  Plain-English notes on how things work
supabase/migrations/   Database structure, applied in order
```

## Status

Foundation: database structure. Next: TD sheet reader, then the fan screens.
