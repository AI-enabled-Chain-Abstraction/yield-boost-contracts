# Yield Boost Protocol

Yield Boost is a cross-chain yield aggregator protocol that leverages AI Agent and adapter contracts to orchestrate funds across chains for maximizing yields.

## System Architecture

The system adopts a **Hub-Spoke** architecture:

- **Management Layer (Hub - Wanchain):** Manager contract serves as the cross-chain ledger center
- **Asset Layer (Spoke - EVM Chains):** Vault contracts deployed on various EVM chains
- **Adapter Layer:** Each DeFi protocol has a dedicated adapter
- **Communication Layer (XPort):** Uses Wanchain XPort for cross-chain messaging
- **Decision Layer (AI Agent):** Off-chain component responsible for strategy optimization and execution

## Core Contracts

### Create2Deployer
Ensures Vault contracts have the same address across different EVM chains.

### Vault
- Sole custodian of user funds
- Manages adapter whitelist
- Handles deposits, withdrawals, and strategy execution
- Upgradeable using UUPS proxy pattern

### Manager
- Cross-chain ledger center
- Manages users' global asset balances
- Handles cross-chain message verification
- Approves withdrawal requests

### Adapter
- BaseAdapter: Base adapter class
- AaveAdapter: Example adapter for Aave V3 protocol
- Ensures funds can only flow back to Vault

## Installation

```bash
# Install Foundry
curl -L https://foundry.paradigm.xyz | bash
foundryup

# Install dependencies
forge install OpenZeppelin/openzeppelin-contracts
forge install OpenZeppelin/openzeppelin-contracts-upgradeable
forge install foundry-rs/forge-std
```

## Compilation

```bash
forge build
```

## Testing

```bash
# Run all tests
forge test

# Run specific test
forge test --match-contract VaultTest

# Show detailed output
forge test -vvv

# Generate gas report
forge test --gas-report
```

## Deployment

1. Copy environment variables file:
```bash
cp .env.example .env
```

2. Edit `.env` file and fill in necessary configurations

3. Deploy contracts:
```bash
# Deploy to local testnet
forge script script/Deploy.s.sol --rpc-url localhost --broadcast

# Deploy to testnet
forge script script/Deploy.s.sol --rpc-url $ARBITRUM_RPC_URL --broadcast --verify

# Deploy to mainnet
forge script script/Deploy.s.sol --rpc-url $MAINNET_RPC_URL --broadcast --verify
```

## Usage Flow

### 1. User Deposit
```solidity
// Approve token
IERC20(asset).approve(vaultAddress, amount);

// Deposit
vault.deposit(amount);
```

### 2. AI Agent Executes Strategy
```solidity
// Encode operation data
bytes memory data = abi.encode(AaveAdapter.Operation.SUPPLY);

// Execute strategy
vault.executeStrategy(adapterAddress, amount, data);
```

### 3. User Withdrawal
```solidity
// Request withdrawal
vault.requestWithdraw(amount);

// Wait for Manager approval...

// Execute withdrawal
vault.executeWithdraw();
```

## Security Features

1. **Adapter Isolation Principle**: All external DeFi interactions must go through adapters
2. **Fund Closed-Loop Enforcement**: Adapters ensure funds can only flow back to Vault
3. **Whitelist Mechanism**: Both Vault and Manager maintain whitelists
4. **Agent Permission Minimization**: Agent only has trigger permission, no configuration or withdrawal rights
5. **Emergency Pause**: Administrators can pause specific adapters or the entire Vault

## Contract Addresses

Contract addresses will be updated here after deployment.

## Audit

Contract code should undergo professional security audit before mainnet deployment.

## License

MIT License
