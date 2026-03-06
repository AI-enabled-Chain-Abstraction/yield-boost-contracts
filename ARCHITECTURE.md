# Yield Boost Protocol 架构文档

## 1. 系统架构概览

```mermaid
graph TB
    subgraph "Hub Chain - Wanchain"
        Manager[Manager<br/>全局账本中心]
        YBToken[ybToken<br/>收据代币]
        Manager --> YBToken
    end

    subgraph "Spoke Chain A"
        VaultA[Vault A]
        AaveA[Aave Adapter]
        BridgeA[Bridge Adapter]
        VaultA --> AaveA
        VaultA --> BridgeA
    end

    subgraph "Spoke Chain B"
        VaultB[Vault B]
        AaveB[Aave Adapter]
        BridgeB[Bridge Adapter]
        VaultB --> AaveB
        VaultB --> BridgeB
    end

    User[用户] --> VaultA
    User --> VaultB
    User -->|提款/查询| Manager
    Agent[AI Agent] --> VaultA
    Agent --> VaultB

    VaultA <-->|XPort 跨链消息| Manager
    VaultB <-->|XPort 跨链消息| Manager
    BridgeA -.->|资产跨链| BridgeB

    style Manager fill:#f9f,stroke:#333
    style YBToken fill:#ffa,stroke:#333
    style VaultA fill:#bbf,stroke:#333
    style VaultB fill:#bbf,stroke:#333
    style Agent fill:#ffa,stroke:#333
```

**核心设计**：Hub-Spoke 架构，Manager 作为中心账本部署在 Wanchain，Vault 作为资产托管分布在各 EVM 链，通过 XPort 进行跨链通信。使用 ybToken 收据代币模型进行收益分配。

---

## 2. 核心合约结构

```mermaid
classDiagram
    class Manager {
        +mapping ybTokens
        +mapping totalUnderlyingAssets
        +mapping vaultTrackedBalance
        +VaultInfo[] vaultList
        +withdraw(assetId, ybAmount, targetChainId)
        +wmbReceive()
        +createYBToken()
        +addVault()
        -_handleDeposit()
        -_handleProfitReport()
        -_handleWithdrawFailed()
        -_routeWithdrawalToChain()
        -_routeWithdrawalAuto()
    }

    class YBToken {
        +address manager
        +mint(to, amount) onlyManager
        +burn(from, amount) onlyManager
        +decimals()
    }

    class Vault {
        +address asset
        +address agent
        +mapping approvedAdapters
        +deposit()
        +depositFor()
        +depositToStrategy()
        +withdrawFromStrategy()
        +bridgeOut()
        +reportProfit()
        +wmbReceive()
        -_handleWithdraw()
        -_withdrawFromAdapters()
    }

    class BaseAdapter {
        <<abstract>>
        +address vault
        +address asset
        +deposit()
        +withdraw()
        +harvest()
        #_deposit()*
        #_withdraw()*
        #_harvest()*
    }

    class AaveAdapter {
        -address AAVE_POOL
        -address A_TOKEN
        #_deposit()
        #_withdraw()
        #_harvest()
    }

    class BaseBridgeAdapter {
        <<abstract>>
        +address vault
        +bridge()
        #_bridge()*
    }

    class WanBridgeAdapter {
        -address WAN_BRIDGE
        #_bridge()
    }

    class Create2Deployer {
        +deploy()
        +computeAddress()
    }

    Manager --> YBToken : 铸造/销毁
    BaseAdapter <|-- AaveAdapter
    BaseBridgeAdapter <|-- WanBridgeAdapter
    Vault --> BaseAdapter
    Vault --> BaseBridgeAdapter
    Manager ..> Vault : 跨链消息
```

**合约职责**：
- **Manager**: 全局账本，ybToken 管理，收益分配（通过汇率自动提升），提款路由
- **YBToken**: 收据代币（如 ybUSDT、ybUSDC），代表用户在协议中的份额
- **Vault**: 资产托管，策略执行，自动处理来自 Manager 的提款指令
- **Adapter**: DeFi 协议适配，资金闭环保证
- **BridgeAdapter**: 跨链桥接适配
- **Create2Deployer**: 确保 Vault 跨链地址一致

---

## 3. ybToken 收据代币模型

### 核心概念

ybToken 是 ERC-4626 风格的收据代币，代表用户在协议中的份额。每种底层资产对应一个 ybToken（如 USDT → ybUSDT，USDC → ybUSDC）。

**汇率公式**：
```
exchangeRate = totalUnderlyingAssets / ybToken.totalSupply()
```

- **存款时**：`ybAmount = depositAmount × totalSupply / totalUnderlyingAssets`
- **提款时**：`underlyingAmount = ybAmount × totalUnderlyingAssets / totalSupply`
- **首次存款**：1:1 汇率（ybAmount = depositAmount）

### 收益分配原理

```mermaid
graph LR
    A[Vault 报告收益] -->|profit| B[Manager]
    B --> C[totalUnderlyingAssets += profit]
    C --> D[汇率自动上升]
    D --> E[每个 ybToken 代表更多底层资产]

    style C fill:#afa
    style E fill:#afa
```

**优势对比（vs 旧 rewardIndex 模型）**：

| 特性 | ybToken 模型 | rewardIndex 模型 |
|------|------------|----------------|
| 收益分配 | 汇率自动上升 | 需要计算索引差 |
| 用户操作 | 无需手动结算 | 每次操作需 settleReward |
| 精度 | 标准 ERC20 精度 | 需要 1e27 高精度 |
| 状态变量 | totalUnderlyingAssets | userBalances + totalDeposits + rewardIndex + snapshot |
| 可组合性 | ybToken 可流通/抵押 | 余额仅在合约内 |
| 复杂度 | 简单 | 复杂 |

### 示例

```
初始状态：
  用户A 存入 1000 USDT → 铸造 1000 ybUSDT
  totalSupply = 1000, totalUnderlying = 1000
  汇率 = 1.0

收益报告：+100 USDT 收益
  totalSupply = 1000, totalUnderlying = 1100
  汇率 = 1.1

用户B 存入 1100 USDT → 铸造 1000 ybUSDT (1100 × 1000 / 1100)
  totalSupply = 2000, totalUnderlying = 2200
  汇率 = 1.1

用户A 提取 1000 ybUSDT → 获得 1100 USDT (1000 × 2200 / 2000)
  totalSupply = 1000, totalUnderlying = 1100
  汇率 = 1.1
```

---

## 4. 用户存款流程

```mermaid
sequenceDiagram
    participant User
    participant Vault
    participant XPort
    participant Manager
    participant YBToken

    User->>Vault: 1. deposit(amount)
    Vault->>Vault: 2. 接收代币
    Vault->>Vault: 3. lastReportedAssets += amount
    Vault->>XPort: 4. dispatchMessageV2(DEPOSIT)
    XPort->>Manager: 5. wmbReceive(DEPOSIT)
    Manager->>Manager: 6. 计算 ybAmount
    Note over Manager: ybAmount = amount × totalSupply / totalUnderlying<br/>(首次存款: ybAmount = amount)
    Manager->>YBToken: 7. mint(user, ybAmount)
    Manager->>Manager: 8. totalUnderlyingAssets += amount
    Manager->>Manager: 9. vaultTrackedBalance += amount
    Manager-->>User: 10. Emit DepositProcessed
```

**关键点**：
1. Vault 接收资产并更新本地基线
2. 通过 XPort 发送跨链消息到 Manager
3. Manager 根据当前汇率计算应铸造的 ybToken 数量
4. 铸造 ybToken 到用户在 Wanchain 的地址
5. 用户可在任意链存款，ybToken 统一在 Wanchain

---

## 5. 策略执行流程

```mermaid
sequenceDiagram
    participant Agent
    participant Vault
    participant Adapter
    participant DeFi
    participant Manager

    Agent->>Vault: 1. depositToStrategy(adapter, amount)
    Vault->>Vault: 2. 检查白名单和余额
    Vault->>Adapter: 3. approve(adapter, amount)
    Vault->>Adapter: 4. adapter.deposit(amount, data)
    Adapter->>Adapter: 5. 从 Vault 转入资产
    Adapter->>DeFi: 6. 调用 DeFi 协议存款
    Note over Adapter,DeFi: onBehalfOf 强制为 Vault
    DeFi-->>Vault: 7. 收益凭证(如 aToken)归 Vault
    Adapter-->>Vault: 8. 返回成功

    Agent->>Vault: 9. reportProfit()
    Vault->>Vault: 10. 计算总资产和收益
    Vault->>Manager: 11. 发送 PROFIT_REPORT 消息
    Manager->>Manager: 12. totalUnderlyingAssets += profit
    Note over Manager: 汇率自动上升，所有 ybToken 持有者受益
```

**安全机制**：
1. Agent 只有执行权限，无配置和提款权限
2. Adapter 白名单机制
3. 资金闭环：DeFi 收益凭证强制归属 Vault
4. 收益通过汇率自动分配给所有 ybToken 持有者

---

## 6. 用户提款流程（新）

```mermaid
sequenceDiagram
    participant User
    participant Manager
    participant YBToken
    participant XPort
    participant Vault as Vault (目标链)
    participant Adapter as DeFi Adapter

    User->>Manager: 1. withdraw(assetId, ybAmount, targetChainId)
    Manager->>Manager: 2. 计算 underlyingAmount
    Note over Manager: underlyingAmount = ybAmount × totalUnderlying / totalSupply
    Manager->>YBToken: 3. burn(user, ybAmount)
    Manager->>Manager: 4. totalUnderlyingAssets -= underlyingAmount

    alt targetChainId = 0 (自动选择)
        Manager->>Manager: 5a. 按 vaultTrackedBalance 贪心路由
        Manager->>XPort: 6a. 发送一个或多个 WITHDRAW 消息
    else targetChainId 指定
        Manager->>Manager: 5b. 检查目标链余额充足
        Manager->>XPort: 6b. 发送 WITHDRAW 消息
    end

    XPort->>Vault: 7. wmbReceive(WITHDRAW)
    Vault->>Vault: 8. 检查空闲余额

    alt 空闲余额充足
        Vault->>User: 9a. 直接转账代币
    else 空闲余额不足
        Vault->>Adapter: 9b. 从 DeFi 协议取回资金
        Adapter-->>Vault: 10b. 返回资金
        alt 取回成功
            Vault->>User: 11b. 转账代币
        else 仍然不足（部分失败）
            Vault->>User: 11c. 转账可用部分
            Vault->>Manager: 12c. 发送 WITHDRAW_FAILED
            Manager->>YBToken: 13c. 重新铸造 ybToken 给用户
            Manager->>Manager: 14c. 恢复 totalUnderlyingAssets
        end
    end
```

**核心特性**：

1. **用户直接在 Wanchain 发起提款** — 无需在 Spoke 链操作
2. **自动处理** — Vault 收到 WITHDRAW 消息后全自动执行，无需 Agent 介入
3. **自动回收** — 空闲余额不足时，Vault 自动从所有 DeFi 适配器取回资金
4. **自动路由** — `targetChainId=0` 时按余额从大到小分配到多个 Vault
5. **失败回退** — 提款失败时自动退还 ybToken，用户资产不会丢失

### 提款路由策略

```
targetChainId = 0（自动选择）:
  1. 遍历所有持有该资产的 Vault
  2. 按 vaultTrackedBalance 从大到小排序
  3. 贪心分配：优先从余额最大的 Vault 取款
  4. 按比例计算每个 Vault 的 ybRefundAmount

targetChainId > 0（指定链）:
  1. 找到目标链的 Vault
  2. 检查 vaultTrackedBalance >= underlyingAmount
  3. 不足则 revert（用户需选择其他链或使用自动选择）
```

---

## 7. 跨链资金调配流程

```mermaid
sequenceDiagram
    participant Agent
    participant VaultA as Vault (Chain A)
    participant Bridge
    participant VaultB as Vault (Chain B)

    Agent->>VaultA: 1. bridgeOut(bridgeAdapter, amount, toChainId)
    VaultA->>VaultA: 2. 生成 bridgeId
    VaultA->>Bridge: 3. 调用桥接适配器
    Bridge-->>VaultB: 4. 跨链转移资产
    VaultA->>VaultB: 5. BRIDGE_NOTIFY 消息
    Note over VaultA,VaultB: 消息包含 expectedReceiveAmount
    VaultB->>VaultB: 6. 存储 pendingBridges[bridgeId]

    Agent->>VaultB: 7. confirmBridgeIn(bridgeId)
    VaultB->>VaultB: 8. 验证实际到账金额
    VaultB->>VaultB: 9. lastReportedAssets += actualAmount
    VaultB-->>Agent: 10. Emit BridgedIn
```

**防作恶设计**：
1. 跨链消息预先声明预期到账金额
2. Agent 无法篡改金额，只能确认
3. 合约验证实际到账与预期匹配

---

## 8. 消息类型系统

```mermaid
graph TB
    subgraph "跨链消息类型"
        M1[DEPOSIT<br/>存款通知]
        M2[WITHDRAW<br/>提款指令]
        M3[WITHDRAW_FAILED<br/>提款失败回报]
        M4[PROFIT_REPORT<br/>收益报告]
        M5[BRIDGE_NOTIFY<br/>桥接通知]
    end

    V[Vault] -->|M1| Manager[Manager]
    Manager -->|M2| V
    V -->|M3| Manager
    V -->|M4| Manager
    V -->|M5| V2[另一条链的 Vault]

    style M1 fill:#bfb
    style M2 fill:#fbb
    style M3 fill:#fbb
    style M4 fill:#ffb
    style M5 fill:#fbf
```

**消息结构**：
- **DEPOSIT** (Vault → Manager): `user, amount, asset, timestamp`
- **WITHDRAW** (Manager → Vault): `user, amount, ybRefundAmount, timestamp`
- **WITHDRAW_FAILED** (Vault → Manager): `user, ybRefundAmount, failedAmount, reason, timestamp`
- **PROFIT_REPORT** (Vault → Manager): `totalAssets, profit, duration, timestamp`
- **BRIDGE_NOTIFY** (Vault → Vault): `bridgeId, fromChainId, sentAmount, expectedAmount, asset, timestamp`

**关键字段说明**：
- `ybRefundAmount`：WITHDRAW 消息中携带，WITHDRAW_FAILED 时原样返回，确保精确退还 ybToken
- `failedAmount`：实际未能转出的底层资产金额，用于恢复 totalUnderlyingAssets

---

## 9. 安全机制

```mermaid
mindmap
  root((安全机制))
    资金隔离
      Adapter 隔离原则
      资金闭环强制
      收益凭证归 Vault
    权限控制
      白名单机制
      Agent 权限最小化
      Owner 管理权限
    提款保护
      Vault 自动回收资金
      失败自动退还 ybToken
      ybRefundAmount 精确匹配
    紧急控制
      暂停功能
      适配器禁用
      紧急提款
    跨链安全
      消息来源验证
      金额预先声明
      到账验证
```

**核心原则**：
1. **资金闭环**：所有 DeFi 交互必须通过 Adapter，收益只能回到 Vault
2. **权限分离**：Agent 只能执行策略，Owner 管理配置，用户通过 Manager 控制资金
3. **白名单**：Vault 和 Manager 都维护白名单
4. **提款安全**：失败自动退还 ybToken，用户资金不会丢失
5. **可升级**：使用 UUPS 代理模式，保持灵活性

---

## 10. Adapter 设计模式

```mermaid
classDiagram
    class IAdapter {
        <<interface>>
        +deposit(amount, data)
        +withdraw(amount, data)
        +harvest()
        +getPosition()
        +totalAssets()
        +getReceiptToken()
    }

    class BaseAdapter {
        <<abstract>>
        -address VAULT
        -address ASSET
        +bool enabled
        +deposit() onlyVault
        +withdraw() onlyVault
        +harvest() onlyVault
        #_deposit()* 子类实现
        #_withdraw()* 子类实现
        #_harvest()* 子类实现
        #_getPosition()* 子类实现
    }

    class AaveAdapter {
        -address AAVE_POOL
        -address A_TOKEN
        #_deposit() 调用 Aave supply
        #_withdraw() 调用 Aave withdraw
        #_harvest() 返回 0 (自动复利)
        #_getPosition() 返回 aToken 余额
    }

    IAdapter <|.. BaseAdapter
    BaseAdapter <|-- AaveAdapter
    BaseAdapter <|-- CompoundV3Adapter
    BaseAdapter <|-- WanLendAdapter
    BaseAdapter <|-- BenqAdapter
```

**模板方法模式**：
- BaseAdapter 提供通用逻辑和安全检查
- 子类实现具体 DeFi 协议交互
- 强制资金流向：Vault → Adapter → DeFi → Vault

**Vault 自动回收机制**：
当收到 WITHDRAW 消息且空闲余额不足时，Vault 会自动遍历所有已注册的适配器，尝试取回资金：
```solidity
function _withdrawFromAdapters(uint256 needed) internal returns (uint256 recovered) {
    for (uint256 i = 0; i < _adapterSet.length() && recovered < needed; i++) {
        address adapter = _adapterSet.at(i);
        uint256 adapterBalance = IAdapter(adapter).totalAssets(address(this));
        // 尝试从适配器取回所需金额...
    }
}
```

---

## 11. Create2 跨链部署

```mermaid
graph TB
    subgraph "部署流程"
        A[准备 Vault 字节码] --> B[选择 salt]
        B --> C[计算预期地址]
        C --> D{地址是否符合要求?}
        D -->|否| B
        D -->|是| E[在 Chain A 部署]
        E --> F[在 Chain B 部署]
        F --> G[在 Chain C 部署]
    end

    subgraph "地址计算"
        H[address = keccak256<br/>0xff + deployer + salt + bytecodeHash]
    end

    G --> I[所有链上地址相同]

    style I fill:#afa
```

**优势**：
1. 跨链地址一致，简化用户体验
2. 无需跨链消息传递地址
3. 确定性部署，可预测地址

**要求**：
- Create2Deployer 本身需在各链部署到相同地址
- 字节码必须完全一致（包括构造函数参数）

---

## 12. 技术栈

| 层级 | 技术 | 说明 |
|------|------|------|
| **开发框架** | Foundry | Solidity 开发、测试、部署 |
| **合约语言** | Solidity ^0.8.23 | 使用最新特性和安全改进 |
| **代理模式** | UUPS | 可升级代理，节省 gas |
| **跨链通信** | Wanchain XPort | 消息传递层 |
| **安全库** | OpenZeppelin | 标准合约库 |
| **部署工具** | Create2 | 确定性部署 |
| **收据代币** | ERC20 (YBToken) | ERC-4626 风格汇率模型 |

---

## 13. 关键状态变量

### Manager 核心状态
```solidity
// ybToken 收据代币（每个资产一个）
mapping(bytes32 => YBToken) ybTokens;           // assetId => ybToken

// 所有 Vault 中该资产的底层资产总量
mapping(bytes32 => uint256) totalUnderlyingAssets; // assetId => total

// 每个 Vault 的跟踪余额（用于提款路由）
mapping(uint256 => mapping(address => uint256)) vaultTrackedBalance; // chainId => vault => balance

// Vault 迭代列表
VaultInfo[] vaultList;
```

### Vault 核心状态
```solidity
// 上次报告的总资产（基线）
uint256 lastReportedAssets;

// 待处理的跨链桥接
mapping(bytes32 => BridgeNotifyMessage) pendingBridges;

// 适配器白名单
mapping(address => bool) approvedAdapters;

// 适配器集合（用于自动回收遍历）
EnumerableSet.AddressSet _adapterSet;
```

### YBToken 核心属性
```solidity
address immutable manager;  // 只有 Manager 可以 mint/burn
uint8 immutable _decimals;  // 与底层资产小数位一致
```

---

## 14. Gas 优化

1. **EnumerableSet**: 用于 Adapter 迭代，避免数组删除的高 gas
2. **Immutable 变量**: Vault、Asset 等不变量使用 immutable
3. **批量操作**: registerVaults 支持批量注册
4. **事件索引**: 关键字段使用 indexed 便于查询
5. **短路逻辑**: 先检查简单条件再检查复杂条件
6. **贪心路由**: 自动选择提款时使用贪心算法，减少跨链消息数量
7. **Vault 自动回收**: 减少 Agent 介入，节省链下操作和跨链消息 gas

---

## 15. 升级策略

```mermaid
graph LR
    A[Proxy 合约] -->|delegatecall| B[Implementation V1]
    A -.升级.-> C[Implementation V2]

    D[Owner] -->|调用 upgradeTo| A

    style A fill:#bbf
    style C fill:#bfb
```

**UUPS 模式优势**：
1. 升级逻辑在实现合约中，节省 Proxy gas
2. 需要在实现合约中实现 `_authorizeUpgrade`
3. 只有 Owner 可以升级

**升级注意事项**：
- 保持存储布局兼容
- 新增状态变量只能追加
- 使用 `@custom:oz-upgrades-unsafe-allow constructor`

---

## 16. 边界情况处理

| 场景 | 处理方式 |
|------|---------|
| 首次存款 | 1:1 汇率，ybAmount = depositAmount |
| 铸造取整 | 向下取整（有利于现有持有者） |
| 提款取整 | 向下取整（有利于协议） |
| 指定链余额不足 | revert，用户需选择其他链或使用自动选择 |
| 部分提款失败 | Vault 发送可用金额 + WITHDRAW_FAILED 退还对应比例的 ybToken |
| 多 Vault 分拆失败 | 每个 Vault 独立发送 WITHDRAW_FAILED，Manager 分别处理 |
| vaultTrackedBalance 偏差 | Manager 的跟踪余额可能不精确，Vault 通过 WITHDRAW_FAILED 处理实际不足 |

---

## 总结

Yield Boost Protocol 是一个**跨链收益聚合协议**，核心特点：

- **Hub-Spoke 架构**：中心化账本 + 分布式资产托管
- **ybToken 收据代币**：ERC-4626 风格汇率模型，简洁高效的收益分配
- **全链上提款**：用户在 Wanchain 直接提款，Vault 全自动处理，无需 Agent 介入
- **资金安全**：Adapter 隔离 + 资金闭环 + 白名单机制 + 失败自动退还
- **跨链灵活**：任意链存款 + 自动路由提款 + 资金调配
- **AI 驱动**：Agent 执行策略和收益报告，权限最小化
- **可升级**：UUPS 代理模式，保持演进能力

适用场景：多链资产管理、收益最大化、流动性优化。
