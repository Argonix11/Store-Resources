# Argonix VIP Store — FiveM resource

This small resource connects your FiveM server to your Argonix VIP Store. When a player buys a
package, this resource **pulls** the purchased command(s) from Argonix and runs them in your
server console. Argonix never connects to your server — your server reaches out to Argonix on a
timer, authenticated with your store's secret key.

## Install

1. Copy the `argonix-store` folder into your server's `resources/` directory
   (e.g. `resources/[argonix]/argonix-store`). Keep the name of the folder.

2. Copy the lines from your Argonix dashboard — **VIP Store → your store → Settings → FiveM server
   connection** (press **Show** first, so that they contain your key) — to your `server.cfg`:

   ```cfg
   set argonix_store_secret "YOUR-STORE-SECRET"
   set argonix_store_url "https://argonix.dev/api/store/gameserver"
   add_ace resource.argonix-store command allow
   ensure argonix-store
   ```

   Use `set`, never `sets` or `setr`: those would show the key to players. `argonix_store_url` may be
   left out when it is the address above.

3. Restart the server. The console shows:

   ```
   [argonix-store] version 1.1.0 started
   ```

   Within a minute the store settings show that the server is connected. If something is wrong, the
   console says what (a wrong key, a missing `add_ace` line, Argonix not reachable).

## Update

Replace the folder with the new one and restart the server. The store settings tell you when your
version is old. Coming from version 1.0.0, nothing in `server.cfg` has to change.

## How your package commands should look

Write your package commands in the Argonix dashboard exactly as you would type them in the FiveM
server console.

| You write | What the server runs |
|-----------|----------------------|
| `{player}` or `{identifier}` | The identifier the buyer entered at checkout, e.g. `steam:110000112345678`. Runs right away, also when the player is offline. |
| `{id}` | The number of the player on the server, e.g. `12`. The command **waits until the player is online** (and has been for a minute). |

```
add_principal identifier.{player} group.vip
setjob {id} police 0
```

A buyer can use an identifier that starts with `steam:`, `license:`, `license2:`, `discord:`,
`fivem:`, `xbl:` or `live:`. A Steam ID in numbers (`steam:7656119…`) is changed to the form FiveM uses.

`add_principal` lasts until the server restarts. For a lasting VIP use a command of your framework or
permission resource that saves it.

Commands for the end of the validity run when the time is up. If the player has bought the same
package again, they run only after the last one ends. They run only if at least one start command of the
purchase has run (or the package has none), so nothing is taken from a player who got nothing.

The validity is counted from the payment, not from the moment the player joins.

## What happens when…

- **the server is off or Argonix cannot be reached** — purchases wait and are delivered later. The
  resource asks every 30 seconds, during an outage less and less often, at most 5 to 6 minutes apart.
- **the server restarts in the middle, or a confirmation gets lost** — the resource remembers on the
  disk what it has run, so nothing runs twice.
- **a second server uses the same key** — only one of them gets the purchases; the other one says so in
  the console and takes over when the first one has been silent for 10 minutes. One store belongs to
  one server: remove the key from a test copy of your server.
- **a package's time ends before its first commands could run** — they are not run any more, and
  neither are its commands for the end.

## Security notes

- Keep `argonix_store_secret` private. Anyone with it can read your store's command queue. If it
  leaks, generate a new key in the store settings and update `server.cfg`.
- The resource only ever runs commands your store queued for it; it does not accept any inbound
  connection, and it never prints the key.
