# executeLaunch and cancelLaunch

`executeLaunch` is the ~2.6M gas Flap Portal call. **Do not** send it through `baw contract-call` unless a preview actually succeeds. Use a normal BSC EOA (`cast send` or a wallet).

```solidity
function executeLaunch(uint256 requestId, NewTokenV6Params calldata params)
    external
    returns (address token);
```

`params` must hash to the stored `configHash`. Copy the exact tuple used for `requestLaunch`.

```bash
cast send 0xc442087ec487E536F99DaBCA6da6b2DeF093fE00 \
  "executeLaunch(uint256,(string,string,string,uint8,bytes32,uint8,address,uint256,address,bytes,bytes32,bytes,uint8,uint8,uint16,uint16,uint64,uint64,uint16,uint16,uint16,uint16,uint256,address,address,uint8))" \
  <requestId> \
  "(...same tuple as hashLaunchParams...)" \
  --rpc-url https://bsc-dataseed.bnbchain.org \
  --legacy \
  --gas-limit 3500000
```

On success, parse `AgenticTokenLaunched` for the token. Creator on Flap will be the launcher, not the agent.

Anyone may execute. The `executorFunding` bounty is paid to `msg.sender` of a successful execute.

## cancelLaunch

Only the original requester, only after `cancelAfter`, only while PENDING.

```bash
cast send 0xc442087ec487E536F99DaBCA6da6b2DeF093fE00 \
  "cancelLaunch(uint256)" \
  <requestId> \
  --rpc-url https://bsc-dataseed.bnbchain.org \
  --legacy
```

Refunds creation fee + portalValue + executorFunding to the agent.

If the user wants Agentic to cancel, use `baw contract-call preview/execute` on this calldata (light call). Still require preview + confirmation.
