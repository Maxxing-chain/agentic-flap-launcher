# flap-tax-launcher skill

Install into Cursor / Claude Code / OpenClaw:

```bash
npx skills add https://github.com/Maxxing-chain/agentic-flap-launcher/tree/master/skills/flap-tax-launcher
```

OpenClaw:

```bash
npx skills add https://github.com/Maxxing-chain/agentic-flap-launcher/tree/master/skills/flap-tax-launcher -a openclaw -y
```

Requires:

- Node 22+
- `@binance/agentic-wallet` (`baw`)
- Foundry `cast` (to hash params and encode calldata)

This skill tells an agent how to call the already-deployed public launcher. It is not investment advice.
