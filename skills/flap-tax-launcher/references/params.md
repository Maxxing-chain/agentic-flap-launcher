# NewTokenV6Params

Tuple field order is **exactly** this. Changing order, types, or any value after `requestLaunch` makes `executeLaunch` revert with `ConfigHashMismatch`.

```text
(string name, string symbol, string meta, uint8 dexThresh, bytes32 salt,
 uint8 migratorType, address quoteToken, uint256 quoteAmt, address beneficiary,
 bytes permitData, bytes32 extensionID, bytes extensionData, uint8 dexId,
 uint8 lpFeeProfile, uint16 buyTaxRate, uint16 sellTaxRate, uint64 taxDuration,
 uint64 antiFarmerDuration, uint16 mktBps, uint16 deflationBps, uint16 dividendBps,
 uint16 lpBps, uint256 minimumShareBalance, address dividendToken,
 address commissionReceiver, uint8 tokenVersion)
```

Enums (uint8):

| Field | Required value | Meaning |
| --- | --- | --- |
| `dexThresh` | `1` | FOUR_FIFTHS |
| `migratorType` | `1` | V2_MIGRATOR |
| `dexId` | `0` | DEX0 |
| `lpFeeProfile` | `0` | STANDARD |
| `tokenVersion` | `6` | TOKEN_TAXED_V3 |

Constraints enforced by the launcher:

- `beneficiary` == requester (Agentic BSC address)
- buy and sell tax: at least one non-zero, each ≤ `10000`
- `mktBps + deflationBps + dividendBps + lpBps == 10000`
- `commissionReceiver` is zero or the requester
- `permitData` length is 0

`meta` is the Flap metadata CID string (IPFS), not a full `ipfs://` URL unless that is what you uploaded.

`salt` is `bytes32`. For a vanity token, mine CREATE2 against Flap Portal + Tax V3 impl `0x024f18294970b5c76c0691b87f138A0317156422`. If unused, any unique salt works.

## Hash

Call the launcher (do not hash a different encoding):

```bash
cast call 0xc442087ec487E536F99DaBCA6da6b2DeF093fE00 \
  "hashLaunchParams((string,string,string,uint8,bytes32,uint8,address,uint256,address,bytes,bytes32,bytes,uint8,uint8,uint16,uint16,uint64,uint64,uint16,uint16,uint16,uint16,uint256,address,address,uint8))(bytes32)" \
  "(NAME,SYMBOL,META,1,SALT,1,0x0000000000000000000000000000000000000000,QUOTE_AMT,AGENT,0x,0x0000000000000000000000000000000000000000000000000000000000000000,0x,0,0,BUY_TAX,SELL_TAX,TAX_DURATION,ANTI_FARMER,0,0,10000,0,10000000000000000000000,0x0000000000000000000000000000000000000000,0x0000000000000000000000000000000000000000,6)" \
  --rpc-url https://bsc-dataseed.bnbchain.org
```

Keep the returned `bytes32`. Pass it as `configHash` to `requestLaunch`.
