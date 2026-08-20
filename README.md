# Agentic Flap Tax Launcher (Public)

BNB Chain 上的公开中转合约：任意 [Binance Agentic Wallet](https://web3.binance.com) 都可以请求发 Flap Tax Token V3，任意普通钱包都可以完成真正的造币交易。

已在 BSC 主网部署，源码 MIT 开源。也可作为 Agent Skill 安装（见下方）。

## 主网地址

| 名称 | 地址 |
| --- | --- |
| **Launcher** | [`0xc442087ec487E536F99DaBCA6da6b2DeF093fE00`](https://bscscan.com/address/0xc442087ec487E536F99DaBCA6da6b2DeF093fE00) |
| Flap Portal v5.8.6 | [`0xe2cE6ab80874Fa9Fa2aAE65D277Dd6B8e65C9De0`](https://bscscan.com/address/0xe2cE6ab80874Fa9Fa2aAE65D277Dd6B8e65C9De0) |
| 部署交易 | [`0x4527b44772dc07c71c57471b63173044c7a1c732d337741419d24169a8debc9c`](https://bscscan.com/tx/0x4527b44772dc07c71c57471b63173044c7a1c732d337741419d24169a8debc9c) |
| 手续费接收地址 | `0x22Ac189AcbF01980248bA304a2B72c27B6ae2222` |

示例已发币：[`sauceTest (ST)`](https://flap.sh/bnb/0x7B40AaDC3C196E21a7D034c825b7DEAE36147777) — [`0x7B40AaDC3C196E21a7D034c825b7DEAE36147777`](https://bscscan.com/token/0x7B40AaDC3C196E21a7D034c825b7DEAE36147777)

## 为什么要两步

Agentic Wallet 的 `contract-call preview` 扛不住直接打 Flap Portal（大约 260 万 gas）。拆成两笔之后：

```text
Agent 钱包  --requestLaunch-->  Launcher  --executeLaunch-->  Flap Portal  -->  Tax Token V3
     轻量 (~20 万 gas)              任意 EOA (~260 万 gas)
```

- Agent 只签名 `requestLaunch`，锁住费用和买盘 BNB，并提交 `configHash`。
- 任何人都可以 `executeLaunch`。参数必须和哈希一致，改不了 name、税率、beneficiary。
- 成功后，创世代币回到 Agent；执行赏金付给 `executeLaunch` 的 `msg.sender`。

注意：Flap 页面上的「创建者」是 **Launcher 合约**，不是 Agent 地址。这是 Flap 用 `msg.sender` 记 creator 的规则，无法改。Agent 仍是 `beneficiary`，并拿到创世代币。

## 费用

`requestLaunch` 必须精确发送：

```text
msg.value = 0.01 BNB 创建费 + portalValue + executorFunding
```

| 字段 | 说明 |
| --- | --- |
| `0.01 BNB` | 固定创建费，成功后由部署者 `withdrawCreationFees` 提取 |
| `portalValue` | 转给 Flap 的 BNB。BNB 底池时等于初始买入额 |
| `executorFunding` | 执行赏金，成功后付给执行人；取消时退回 Agent |

一小时后若仍未执行，Agent 可 `cancelLaunch`，退回上述全部锁定 BNB。

## 底池（quote token）

合约本身不白名单 quote，但 **Flap Portal 才是最终能否发成功的门槛**。

- **BNB**：`quoteToken = address(0)`，`quoteAmt = portalValue`（推荐）
- **ERC-20**：Agent 先 `approve` 本合约，执行时精确 `transferFrom`。不支持 fee-on-transfer，也不支持 `permitData`
- Flap 当前曲线文档写过的 BSC 底池主要是 **BNB** 和 **USD1 / lisUSD**，随机代币当底池通常会失败

## 安装为 Skill Hub 技能

任何兼容 [Binance Skills Hub](https://www.binance.com/en/skills) 的 Agent（Cursor、Claude Code、OpenClaw）都可以装这份技能，用自然语言走 `requestLaunch`：

```bash
npx skills add https://github.com/Maxxing-chain/agentic-flap-launcher/tree/master/skills/flap-tax-launcher
```

技能正文在 [`skills/flap-tax-launcher/SKILL.md`](skills/flap-tax-launcher/SKILL.md)。上官方市场需要向 [`binance/binance-skills-hub`](https://github.com/binance/binance-skills-hub) 提 PR；不合并也能从本仓库直接安装。

## 使用教程

### 1. 准备参数

只支持：

- `tokenVersion = TOKEN_TAXED_V3`（6）
- `migratorType = V2_MIGRATOR`（1）
- `beneficiary = Agent 自己的地址`
- 买卖税至少一个非零，且都不超过 10000 bps
- `mktBps + deflationBps + dividendBps + lpBps = 10000`

先算配置哈希（必须和后面 `executeLaunch` 用同一套 struct）：

```bash
cast call 0xc442087ec487E536F99DaBCA6da6b2DeF093fE00 \
  "hashLaunchParams((string,string,string,uint8,bytes32,uint8,address,uint256,address,bytes,bytes32,bytes,uint8,uint8,uint16,uint16,uint64,uint64,uint16,uint16,uint16,uint16,uint256,address,address,uint8))(bytes32)" \
  "(...NewTokenV6Params...)" \
  --rpc-url https://bsc-dataseed.bnbchain.org
```

也可以本地：`keccak256(abi.encode(params))`。

### 2. Agent 发起请求

BNB 底池、买入 `0.05 BNB`、赏金 `0.01 BNB` 时：

```text
value = 0.01 + 0.05 + 0.01 = 0.07 BNB = 70000000000000000 wei
```

```bash
baw contract-call preview \
  --binanceChainId 56 \
  --from <你的 Agent 地址> \
  --to 0xc442087ec487E536F99DaBCA6da6b2DeF093fE00 \
  --value 70000000000000000 \
  --inputData 0x<requestLaunch calldata> \
  --json

baw contract-call execute --requestId <preview 返回的 requestId> --json
```

`requestLaunch` 签名：

```solidity
function requestLaunch(
    bytes32 configHash,
    address quoteToken,
    uint256 quoteAmount,
    uint256 portalValue,
    uint256 executorFunding
) external payable returns (uint256 requestId);
```

链上确认后，读 `nextRequestId` 或 `LaunchRequested` 事件得到 `requestId`。

### 3. 任意钱包执行发币

```bash
cast send 0xc442087ec487E536F99DaBCA6da6b2DeF093fE00 \
  "executeLaunch(uint256,(string,string,string,uint8,bytes32,uint8,address,uint256,address,bytes,bytes32,bytes,uint8,uint8,uint16,uint16,uint64,uint64,uint16,uint16,uint16,uint16,uint256,address,address,uint8))" \
  <requestId> \
  "(...和 request 时完全相同的 NewTokenV6Params...)" \
  --rpc-url https://bsc-dataseed.bnbchain.org \
  --legacy \
  --gas-limit 3500000
```

建议 gas limit ≥ 3,000,000。成功后查 `AgenticTokenLaunched` 拿 token 地址。

### 4. 取消（可选）

请求后 1 小时仍是 `PENDING`，发起请求的 Agent 可以：

```bash
cast send 0xc442087ec487E536F99DaBCA6da6b2DeF093fE00 \
  "cancelLaunch(uint256)" <requestId>
```

## 本地开发

```bash
forge install OpenZeppelin/openzeppelin-contracts@v5.4.0
forge install foundry-rs/forge-std
forge test
```

部署自己的实例：

```bash
forge script script/DeployAgenticFlapTaxLauncherPublic.s.sol \
  --rpc-url https://bsc-dataseed.bnbchain.org \
  --broadcast --legacy --private-key $DEPLOYER_KEY
```

构造函数参数：Flap Portal `0xe2cE6ab80874Fa9Fa2aAE65D277Dd6B8e65C9De0`。`msg.sender` 成为 `feeRecipient`。

源码已在 Sourcify 完全匹配验证（runtime + creation）：

https://sourcify.dev/#/lookup/0xc442087ec487E536F99DaBCA6da6b2DeF093fE00

BscScan 可手动 Verify：编译器 `0.8.24`、optimizer `200`、EVM `cancun`，构造参数为 Portal 地址，扁平化文件见 `verification/AgenticFlapTaxLauncherPublic.flattened.sol`。

## 安全说明

- 无升级代理，无 operator 白名单
- 执行人不能改 Agent 提交的参数
- 创建费按记账提取，不能抽走别人锁定的 BNB
- 不要把私钥发到聊天或提交进仓库

实现参考了 [amrxingyu/agentic-flap-tax-launcher](https://github.com/amrxingyu/agentic-flap-tax-launcher) 的两步模式，去掉了固定 Operator，改为公开执行。
