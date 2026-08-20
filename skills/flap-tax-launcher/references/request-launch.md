# requestLaunch (Agentic Wallet)

```solidity
function requestLaunch(
    bytes32 configHash,
    address quoteToken,
    uint256 quoteAmount,
    uint256 portalValue,
    uint256 executorFunding
) external payable returns (uint256 requestId);
```

For BNB quote: `quoteToken = 0x0000000000000000000000000000000000000000` and `quoteAmount = portalValue`.

`msg.value` must equal `10000000000000000 + portalValue + executorFunding` (0.01 BNB fee).

## Encode

```bash
cast calldata "requestLaunch(bytes32,address,uint256,uint256,uint256)" \
  <configHash> \
  0x0000000000000000000000000000000000000000 \
  <quoteAmtWei> \
  <portalValueWei> \
  <executorFundingWei>
```

## Preview then execute

```bash
baw wallet settings --json

baw contract-call preview \
  --binanceChainId 56 \
  --from <AGENT_BSC_ADDRESS> \
  --to 0xc442087ec487E536F99DaBCA6da6b2DeF093fE00 \
  --value <msgValueWei> \
  --inputData <calldata> \
  --json
```

Only if preview `success` is true and `simulationErrorDetail` is null:

1. Show the user `parsedTx`, `simulationResult.balanceChanges`, `risks`.
2. Wait for explicit confirmation.
3. Run:

```bash
baw contract-call execute --requestId <preview.requestId> --json
```

If preview fails, stop. There is no `requestId` to execute.

## After broadcast

Wait for the Agentic tx hash, then:

```bash
cast call 0xc442087ec487E536F99DaBCA6da6b2DeF093fE00 \
  "requests(uint256)(address,bytes32,address,uint256,uint256,uint256,uint64,uint8)" \
  <requestId> \
  --rpc-url https://bsc-dataseed.bnbchain.org
```

`uint8 status`: `1` PENDING, `2` EXECUTED, `3` CANCELLED.

ERC-20 quote: the agent must `approve` the launcher for `quoteAmount` **before** `executeLaunch` (not required for `requestLaunch`). This skill does not support `permitData`.
