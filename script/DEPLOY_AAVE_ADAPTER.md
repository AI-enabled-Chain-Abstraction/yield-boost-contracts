# AaveAdapter 部署指南

本文档说明如何在各个链上部署 AaveAdapter 合约。

## 前置条件

1. 已部署 Vault 合约
2. 目标链上已有 Aave V3 协议
3. 已知目标资产的 aToken 地址

## 环境变量配置

在 `.env` 文件中配置以下变量：

```bash
# 部署者私钥
PRIVATE_KEY=your_private_key_here

# Vault 地址（已部署的 Vault proxy 地址）
VAULT_ADDRESS=0x...

# 资产地址（如 USDC）
ASSET_ADDRESS=0x...

# Aave V3 Pool 地址（因链而异）
AAVE_POOL_ADDRESS=0x...

# aToken 地址（如 aUSDC）
A_TOKEN_ADDRESS=0x...
```

## Aave V3 地址参考

### Arbitrum One

```bash
# USDC
ASSET_ADDRESS=0xaf88d065e77c8cC2239327C5EDb3A432268e5831
AAVE_POOL_ADDRESS=0x794a61358D6845594F94dc1DB02A252b5b4814aD
A_TOKEN_ADDRESS=0x724dc807b04555b71ed48a6896b6F41593b8C637  # aArbUSDCn

# USDT
ASSET_ADDRESS=0xFd086bC7CD5C481DCC9C85ebE478A1C0b69FCbb9
A_TOKEN_ADDRESS=0x6ab707Aca953eDAeFBc4fD23bA73294241490620  # aArbUSDT
```

### Optimism

```bash
# USDC
ASSET_ADDRESS=0x0b2C639c533813f4Aa9D7837CAf62653d097Ff85
AAVE_POOL_ADDRESS=0x794a61358D6845594F94dc1DB02A252b5b4814aD
A_TOKEN_ADDRESS=0x38d693cE1dF5AaDF7bC62595A37D667aD57922e5  # aOptUSDC

# USDT
ASSET_ADDRESS=0x94b008aA00579c1307B0EF2c499aD98a8ce58e58
A_TOKEN_ADDRESS=0x6ab707Aca953eDAeFBc4fD23bA73294241490620  # aOptUSDT
```

### Polygon

```bash
# USDC
ASSET_ADDRESS=0x2791Bca1f2de4661ED88A30C99A7a9449Aa84174
AAVE_POOL_ADDRESS=0x794a61358D6845594F94dc1DB02A252b5b4814aD
A_TOKEN_ADDRESS=0x625E7708f30cA75bfd92586e17077590C60eb4cD  # aPolUSDC

# USDT
ASSET_ADDRESS=0xc2132D05D31c914a87C6611C10748AEb04B58e8F
A_TOKEN_ADDRESS=0x6ab707Aca953eDAeFBc4fD23bA73294241490620  # aPolUSDT
```

### Base

```bash
# USDC
ASSET_ADDRESS=0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913
AAVE_POOL_ADDRESS=0xA238Dd80C259a72e81d7e4664a9801593F98d1c5
A_TOKEN_ADDRESS=0x4e65fE4DbA92790696d040ac24Aa414708F5c0AB  # aBasUSDC
```

### Avalanche

```bash
# USDC
ASSET_ADDRESS=0xB97EF9Ef8734C71904D8002F8b6Bc66Dd9c48a6E
AAVE_POOL_ADDRESS=0x794a61358D6845594F94dc1DB02A252b5b4814aD
A_TOKEN_ADDRESS=0x625E7708f30cA75bfd92586e17077590C60eb4cD  # aAvaUSDC
```

> 注意：以上地址仅供参考，请在部署前前往 [Aave V3 官方文档](https://docs.aave.com/developers/deployed-contracts/v3-mainnet) 确认最新地址。

## 部署步骤

### 1. 配置环境变量

编辑 `.env` 文件，填入对应链的配置：

```bash
# 示例：在 Arbitrum 上部署 USDC AaveAdapter
VAULT_ADDRESS=0x1234...  # 你的 Vault 地址
ASSET_ADDRESS=0xaf88d065e77c8cC2239327C5EDb3A432268e5831  # USDC
AAVE_POOL_ADDRESS=0x794a61358D6845594F94dc1DB02A252b5b4814aD
A_TOKEN_ADDRESS=0x724dc807b04555b71ed48a6896b6F41593b8C637  # aArbUSDCn
```

### 2. 执行部署脚本

```bash
# 部署到 Arbitrum
forge script script/DeployAaveAdapter.s.sol \
    --rpc-url $ARBITRUM_RPC_URL \
    --broadcast \
    --verify

# 部署到 Optimism
forge script script/DeployAaveAdapter.s.sol \
    --rpc-url $OPTIMISM_RPC_URL \
    --broadcast \
    --verify

# 部署到 Polygon
forge script script/DeployAaveAdapter.s.sol \
    --rpc-url polygon \
    --broadcast \
    --verify
```

### 3. 将 Adapter 添加到 Vault 白名单

部署完成后，需要调用 Vault 合约的 `addAdapter` 函数将新部署的 Adapter 添加到白名单：

**方法一：使用部署脚本**
```bash
# 在 .env 中设置 ADAPTER_ADDRESS
export ADAPTER_ADDRESS=0x...  # 刚刚部署的 AaveAdapter 地址

# 运行脚本
forge script script/AddAdapterToVault.s.sol \
    --rpc-url $RPC_URL \
    --broadcast
```

**方法二：使用 cast 命令行工具**
```bash
cast send $VAULT_ADDRESS \
    "addAdapter(address)" \
    $ADAPTER_ADDRESS \
    --rpc-url $RPC_URL \
    --private-key $PRIVATE_KEY
```

### 4. 验证部署

验证 Adapter 已正确添加到白名单：

```bash
# 查询 Adapter 是否已添加
cast call $VAULT_ADDRESS \
    "approvedAdapters(address)(bool)" \
    $ADAPTER_ADDRESS \
    --rpc-url $RPC_URL
```

应该返回 `true`。

## 多链部署示例脚本

如果需要在多个链上部署，可以创建一个批量部署脚本：

```bash
#!/bin/bash

# 定义要部署的链和资产
declare -A CHAINS=(
    ["arbitrum"]="ARBITRUM_RPC_URL"
    ["optimism"]="OPTIMISM_RPC_URL"
    ["polygon"]="polygon"
)

# 为每条链部署
for chain in "${!CHAINS[@]}"; do
    echo "Deploying to $chain..."

    # 根据链设置不同的环境变量
    export VAULT_ADDRESS="..."  # 设置对应链的 Vault 地址
    export ASSET_ADDRESS="..."  # 设置对应资产地址
    export AAVE_POOL_ADDRESS="..."
    export A_TOKEN_ADDRESS="..."

    # 执行部署
    forge script script/DeployAaveAdapter.s.sol \
        --rpc-url ${CHAINS[$chain]} \
        --broadcast \
        --verify

    echo "Deployed on $chain"
done
```

## 故障排查

### 1. 部署失败：Invalid vault

确保 `VAULT_ADDRESS` 是正确的 Vault 合约地址，且不是零地址。

### 2. 部署失败：Invalid aave pool

确保 `AAVE_POOL_ADDRESS` 是正确的 Aave V3 Pool 地址。可以在 [Aave 官方文档](https://docs.aave.com/developers/deployed-contracts/v3-mainnet) 查询。

### 3. 验证失败

确保在执行脚本时添加了 `--verify` 参数，并且 `.env` 中配置了正确的 Etherscan API Key。

### 4. Gas 费用不足

确保部署账户在目标链上有足够的原生代币支付 gas 费用。

## 注意事项

1. **确认 Aave V3 地址**：不同链上的 Pool 和 aToken 地址不同，务必确认
2. **资产精度**：注意不同资产的小数位数（USDC/USDT 通常是 6 位）
3. **白名单管理**：部署后必须添加到 Vault 白名单才能使用
4. **测试网部署**：建议先在测试网（如 Arbitrum Sepolia）部署测试
5. **安全审计**：生产环境部署前应进行安全审计
6. **owner 权限**：只有 Vault 的 owner 可以添加/删除 Adapter

## 相关资源

- [Aave V3 官方文档](https://docs.aave.com/developers/)
- [Aave V3 部署地址](https://docs.aave.com/developers/deployed-contracts/v3-mainnet)
- [Foundry 文档](https://book.getfoundry.sh/)
