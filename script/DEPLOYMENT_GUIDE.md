# 部署指南

本指南说明如何使用拆分后的部署脚本来部署合约，确保相同资产在不同链上有相同的 Vault 地址。

## 部署流程

### 1. 部署 Create2Deployer (在所有链上)

**重要**: Create2Deployer 必须在所有链上有相同的地址。为此，请确保：
- 使用相同的 deployer 地址
- 在所有链上使用相同的 nonce

```bash
# 在每条链上执行
forge script script/DeployCreate2Deployer.s.sol:DeployCreate2DeployerScript --rpc-url $RPC_URL --broadcast
```

记录部署的 Create2Deployer 地址，确保所有链上地址一致。

### 2. 部署并初始化 Manager (仅在 Wanchain 上)

```bash
# 设置环境变量
export XPORT_ADDRESS=<xport_address>

# 在 Wanchain 上执行
forge script script/DeployManager.s.sol:DeployManagerScript --rpc-url $WANCHAIN_RPC_URL --broadcast
```

### 3. 部署 Vault Implementation (在各个 Spoke 链上，每条链只需部署一次)

```bash
# 设置环境变量
export CREATE2_DEPLOYER_ADDRESS=<create2_deployer_address>

# 在每条 Spoke 链上执行（只需执行一次）
forge script script/DeployVaultImplementation.s.sol:DeployVaultImplementationScript --rpc-url $RPC_URL --broadcast
```

**重要**: 
- 每条链上只需部署一次 Vault Implementation
- 所有不同资产的 Vault proxy 都共用这一个 Implementation
- 记录部署的 Implementation 地址，后续部署 Vault proxy 时需要使用

### 4. 部署 Vault Proxy (在各个 Spoke 链上，每个资产一个)

```bash
# 设置环境变量
export CREATE2_DEPLOYER_ADDRESS=<create2_deployer_address>
export VAULT_IMPLEMENTATION_ADDRESS=<vault_implementation_address>  # 步骤3部署的地址
export ASSET_SYMBOL=<asset_symbol>    # 例如 "USDT"
export ASSET_ADDRESS=<asset_address>
export XPORT_ADDRESS=<xport_address>
export MANAGER_ADDRESS=<manager_address>
export MANAGER_CHAIN_ID=<manager_chain_id>
export AGENT_ADDRESS=<agent_address>

# 为每个资产部署 Vault proxy
forge script script/DeployVault.s.sol:DeployVaultScript --rpc-url $RPC_URL --broadcast
```

**注意**: 
- 相同的 `ASSET_SYMBOL` 会在所有链上生成相同的 Vault proxy 地址
- 所有 Vault proxy 共用同一个 `VAULT_IMPLEMENTATION_ADDRESS`
- 可以为多个资产（USDT、USDC、DAI 等）部署多个 Vault proxy
- 脚本会输出预计算的地址，可以在部署前验证

### 5. 初始化 Vault (在各个 Spoke 链上)

```bash
# 设置环境变量
export VAULT_PROXY_ADDRESS=<vault_proxy_address>
export ASSET_ADDRESS=<asset_address>
export XPORT_ADDRESS=<xport_address>
export MANAGER_ADDRESS=<manager_proxy_address>
export MANAGER_CHAIN_ID=<wanchain_chain_id>
export AGENT_ADDRESS=<agent_address>

# 在每条 Spoke 链上执行
forge script script/InitializeVault.s.sol:InitializeVaultScript --rpc-url $RPC_URL --broadcast
```

## 环境变量说明

创建 `.env` 文件并设置以下变量：

```bash
# 部署者私钥
PRIVATE_KEY=your_private_key

# Create2Deployer 地址 (所有链上应该相同)
CREATE2_DEPLOYER_ADDRESS=0x...

# Vault Implementation 地址 (每条链上部署一次，所有 Vault 共用)
VAULT_IMPLEMENTATION_ADDRESS=0x...

# 资产配置 (例如 USDT)
ASSET_SYMBOL=USDT              # 资产符号，用于生成确定性地址
ASSET_ADDRESS=0x...            # 资产在当前链上的地址

# XPort 跨链桥地址
XPORT_ADDRESS=0x...

# Manager 相关
MANAGER_PROXY_ADDRESS=0x...
MANAGER_CHAIN_ID=888  # Wanchain

# Vault 相关
VAULT_PROXY_ADDRESS=0x...
AGENT_ADDRESS=0x...
```

## 验证跨链地址一致性

在部署 Vault 之前，可以在不同链上预计算地址：

```bash
# 在链 A 上
forge script script/DeployVault.s.sol:DeployVaultScript --rpc-url $CHAIN_A_RPC --sig "run()"

# 在链 B 上
forge script script/DeployVault.s.sol:DeployVaultScript --rpc-url $CHAIN_B_RPC --sig "run()"
```

检查输出的 "Predicted Vault proxy address" 是否一致。

## 关键点

1. **Create2Deployer 地址一致性**: 这是实现跨链地址一致的基础
2. **Vault Implementation 共享**: 
   - 每条链上只需部署一次 Vault Implementation
   - 所有不同资产的 Vault proxy 共用同一个 Implementation
   - 使用 CREATE2 部署，确保在所有链上地址一致
3. **Salt 计算**: 
   - Implementation 使用固定 salt: `"VaultImplementation"`
   - Proxy 基于 `ASSET_SYMBOL`（如 "USDT"），相同资产符号会生成相同的 salt
4. **资产地址可以不同**: 同一资产在不同链上的合约地址可以不同（如 USDT 在 Arbitrum 和 Optimism 上地址不同）
5. **初始化分离**: 将初始化与部署分离，简化了 CREATE2 的 bytecode，更容易实现地址一致性
6. **幂等性**: 脚本支持重复执行，如果合约已部署则跳过

## 示例：部署 USDT Vault

```bash
# 1. 在所有链上部署 Create2Deployer (假设地址为 0x1234...)
export CREATE2_DEPLOYER_ADDRESS=0x1234...

# 2. 在 Wanchain 上部署并初始化 Manager
export XPORT_ADDRESS=0xabcd...
forge script script/DeployManager.s.sol:DeployManagerScript --rpc-url $WANCHAIN_RPC --broadcast
# (假设 Manager proxy 地址为 0x5678...)

# 3. 在 Arbitrum 上部署 Vault Implementation (只需一次)
forge script script/DeployVaultImplementation.s.sol:DeployVaultImplementationScript --rpc-url $ARBITRUM_RPC --broadcast
# (假设 Implementation 地址为 0x9abc...)

# 4. 在 Arbitrum 上部署 USDT Vault Proxy
export VAULT_IMPLEMENTATION_ADDRESS=0x9abc...
export ASSET_SYMBOL=USDT
forge script script/DeployVault.s.sol:DeployVaultScript --rpc-url $ARBITRUM_RPC --broadcast

# 5. 在 Arbitrum 上部署 USDC Vault Proxy (复用同一个 Implementation)
export VAULT_IMPLEMENTATION_ADDRESS=0x9abc...
export ASSET_SYMBOL=USDC
forge script script/DeployVault.s.sol:DeployVaultScript --rpc-url $ARBITRUM_RPC --broadcast

# 6. 在 Optimism 上部署 Vault Implementation (只需一次)
forge script script/DeployVaultImplementation.s.sol:DeployVaultImplementationScript --rpc-url $OPTIMISM_RPC --broadcast
# (地址应该也是 0x9abc...，因为使用 CREATE2)

# 7. 在 Optimism 上部署 USDT Vault Proxy
export VAULT_IMPLEMENTATION_ADDRESS=0x9abc...
export ASSET_SYMBOL=USDT
forge script script/DeployVault.s.sol:DeployVaultScript --rpc-url $OPTIMISM_RPC --broadcast

# 注意: 
# - 使用相同的 ASSET_SYMBOL="USDT"，会在所有链上生成相同的 Vault proxy 地址
# - 每条链上的所有 Vault proxy 共用同一个 Implementation
# - Implementation 地址在所有链上也是相同的（通过 CREATE2）
```

## 故障排除

### 地址不一致

如果在不同链上得到不同的 Vault 地址，检查：
1. Create2Deployer 地址是否一致
2. ASSET_SYMBOL 是否完全相同（包括大小写）
3. Vault implementation 的 bytecode 是否相同（Solidity 版本、优化设置等）
4. 编译器版本和优化设置是否完全一致

### 重复执行脚本

脚本支持幂等性：
- 如果 Vault implementation 已部署，会复用现有地址
- 如果 Vault proxy 已部署，会跳过部署步骤
- 可以安全地重复执行相同的部署命令

### 初始化失败

确保：
1. Vault 尚未初始化（initializer 只能调用一次）
2. 所有参数地址有效且非零地址
3. 调用者有足够的权限
