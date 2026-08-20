---
name: flap-tax-launcher
description: |
  Use when the user wants to launch a Flap Tax Token V3 on BNB Chain through a Binance Agentic Wallet,
  call requestLaunch / executeLaunch / cancelLaunch on the public launcher, encode Flap NewTokenV6Params,
  set buy/sell tax, pick a quote token / bonding-curve buy amount, or asks how an agent can issue a Flap tax token
  without calling Flap Portal directly.
metadata:
  author: Maxxing-chain
  version: 0.1.0
license: MIT
openclaw:
  requires:
    bins:
      - baw
    install:
      - kind: node
        package: "@binance/agentic-wallet"
        bins: [baw]
        label: Install Binance Agentic Wallet CLI (npm)
---

# Flap Tax Launcher (Public)

Permissionless two-step launch of **Flap Tax Token V3** on BSC. The Agentic Wallet only submits a light `requestLaunch`. Any EOA can finish the heavy `executeLaunch`.

This skill drives `baw contract-call` plus `cast`/`forge`. It does **not** replace the official `binance-agentic-wallet` skill.

## Live contract (BSC)

| Item | Value |
| --- | --- |
| Launcher | `0xc442087ec487E536F99DaBCA6da6b2DeF093fE00` |
| Flap Portal | `0xe2cE6ab80874Fa9Fa2aAE65D277Dd6B8e65C9De0` |
| Chain | BSC (`--binanceChainId 56`) |
| Creation fee | `0.01` BNB |
| Cancel delay | 1 hour |

Source: https://github.com/Maxxing-chain/agentic-flap-launcher

## Command routing

| User intent | Do this | Reference |
| --- | --- | --- |
| Launch / 发币 / create a Flap tax token with my agent | Encode params → `requestLaunch` via `baw` | [request-launch.md](references/request-launch.md) |
| Finish a pending request / 执行发币 | `executeLaunch` from a **normal EOA**, not Agentic | [execute-launch.md](references/execute-launch.md) |
| Cancel a stuck request | `cancelLaunch` after 1 hour, from the same agent | [execute-launch.md](references/execute-launch.md) |
| Hash / encode NewTokenV6Params | `hashLaunchParams` + exact tuple order | [params.md](references/params.md) |

## Preflight (every conversation)

1. `baw wallet status --json` — must be `CONNECTED`.
2. `baw wallet address --json` — BSC address is the only valid `beneficiary`.
3. `baw wallet settings --json` — `devMode.enabled` must be `true` before any `contract-call`.
4. `baw wallet balance --json` — native BNB must cover `0.01 + portalValue + executorFunding` plus gas.

If developer mode is off, stop and tell the user to enable it in Binance Wallet. Do not preview.

## Hard rules

- **Never** call Flap Portal `newTokenV6` from Agentic Wallet. Preview usually fails (~2.6M gas). Always use this launcher.
- **Never** `baw contract-call execute` without a successful preview `requestId`.
- Show preview `parsedTx`, `simulationResult`, and `risks`. Wait for an explicit yes before execute.
- `beneficiary` **must** equal the connected Agentic BSC address. Do not substitute another wallet.
- `permitData` must be empty. Fee-on-transfer quote tokens will revert.
- `tokenVersion` must be `6` (`TOKEN_TAXED_V3`). `migratorType` must be `1` (`V2_MIGRATOR`).
- Quote token is **not** arbitrary. Prefer `quoteToken = 0x0000000000000000000000000000000000000000` (BNB). Flap may reject random ERC-20s.
- Do **not** call this “Binance-issued” or “AI-certified”. On Flap the creator is the **launcher contract**. The agent is the `beneficiary` and receives creator tokens.
- `--value` for `contract-call` is **wei**.
- Do not give investment advice. Do not promote any ticker.

## Default launch shape (BNB quote)

Use these unless the user overrides them. Confirm every number before broadcasting.

| Field | Default |
| --- | --- |
| `quoteToken` | `0x0000000000000000000000000000000000000000` |
| `quoteAmt` / `portalValue` | user-specified BNB buy (e.g. `0.05 ether`) |
| `executorFunding` | user-specified bounty (e.g. `0.01 ether`) |
| `dexThresh` | `1` (`FOUR_FIFTHS`) |
| `migratorType` | `1` (`V2_MIGRATOR`) |
| `dexId` | `0` |
| `lpFeeProfile` | `0` (STANDARD) |
| `taxDuration` | `100 * 365 days` |
| `antiFarmerDuration` | `30 days` |
| `mktBps` / `deflationBps` / `lpBps` | `0` |
| `dividendBps` | `10000` |
| `dividendToken` | same as `quoteToken` |
| `commissionReceiver` | `0x0000000000000000000000000000000000000000` |
| `tokenVersion` | `6` |
| `minimumShareBalance` | `10000 ether` |
| `permitData` / `extensionData` | empty |
| `extensionID` | `bytes32(0)` |

`msg.value` for `requestLaunch` = `0.01 ether + portalValue + executorFunding`.

## After requestLaunch succeeds

1. Read `LaunchRequested` / `requests(id)` on the launcher. Status `1` = PENDING.
2. Tell the user a **normal BSC wallet** must send `executeLaunch` with the **same** params. Agentic preview of `executeLaunch` is expected to fail.
3. After execute, read `AgenticTokenLaunched` for the token address. Flap page: `https://flap.sh/bnb/<token>`.
