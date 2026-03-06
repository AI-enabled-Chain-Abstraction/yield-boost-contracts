# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

Yield Boost is a cross-chain yield aggregator protocol using a Hub-Spoke architecture. The system leverages AI Agent and adapter contracts to orchestrate funds across chains for maximizing yields. It uses a **ybToken receipt token model** for reward distribution, where exchange rates automatically rise as profits are reported.

**Key Architecture:**
- **Hub (Wanchain):** Manager contract serves as the global ledger, mints/burns ybTokens, and routes withdrawals
- **Spoke (EVM Chains):** Vault contracts deployed on various EVM chains as sole custodians of user funds
- **YBToken:** ERC20 receipt tokens (ybUSDT, ybUSDC, etc.) representing user shares in the protocol
- **Adapters:** Protocol-specific adapters that enforce fund security through a closed-loop design
- **XPort:** Wanchain's cross-chain messaging system for communication
- **AI Agent:** Off-chain component that executes yield strategies with minimal permissions

## Build, Test, and Deployment Commands

### Build
```bash
forge build
```

### Testing
```bash
# Run all tests
forge test

# Run specific test contract
forge test --match-contract VaultTest
forge test --match-contract ManagerTest
forge test --match-contract YBTokenTest

# Run specific test function
forge test --match-test testDeposit

# Show detailed output with verbosity
forge test -vv      # Show console.log output
forge test -vvv     # Show stack traces for failing tests
forge test -vvvv    # Show stack traces for all tests and setup

# Generate gas report
forge test --gas-report

# Run with coverage
forge coverage
```

### Deployment Scripts

The deployment process follows a specific order:

1. **Deploy Create2Deployer** (once per chain):
   ```bash
   forge script script/DeployCreate2Deployer.s.sol --rpc-url $RPC_URL --broadcast --verify
   ```

2. **Deploy Manager** (on Wanchain Hub only):
   ```bash
   forge script script/DeployManager.s.sol --rpc-url $WANCHAIN_RPC_URL --broadcast --verify
   ```

3. **Deploy Vault Implementation** (on each Spoke chain):
   ```bash
   forge script script/DeployVaultImplementation.s.sol --rpc-url $RPC_URL --broadcast --verify
   ```

4. **Deploy Vault Proxy** (on each Spoke chain, uses Create2 for consistent addresses):
   ```bash
   forge script script/DeployVault.s.sol --rpc-url $RPC_URL --broadcast
   ```

5. **Initialize Vault** (on each Spoke chain):
   ```bash
   forge script script/InitializeVault.s.sol --rpc-url $RPC_URL --broadcast
   ```

6. **Deploy Adapters** (on each chain with the respective protocol):

   **Aave V3 Adapter:**
   ```bash
   forge script script/DeployAaveAdapter.s.sol --rpc-url $RPC_URL --broadcast --verify
   ```

   **Compound V3 Adapter:**
   ```bash
   forge script script/DeployCompoundV3Adapter.s.sol --rpc-url $RPC_URL --broadcast --verify
   ```

   **WanLend Adapter:**
   ```bash
   forge script script/DeployWanLendAdapter.s.sol --rpc-url $RPC_URL --broadcast --verify
   ```

   **BENQ Adapter:**
   ```bash
   forge script script/DeployBenqAdapter.s.sol --rpc-url $RPC_URL --broadcast --verify
   ```

See `script/DEPLOYMENT_GUIDE.md` for detailed deployment instructions and adapter-specific deployment guides (`DEPLOY_AAVE_ADAPTER.md`, `DEPLOY_BENQ_ADAPTER.md`, etc.).

### Environment Variables

Copy `.env.example` to `.env` and configure:
- `PRIVATE_KEY`: Deployer private key
- `*_RPC_URL`: RPC endpoints for each chain (Wanchain, Arbitrum, Optimism, BSC, etc.)
- `*_API_KEY`: Etherscan API keys for contract verification
- `XPORT_ADDRESS`: Wanchain XPort contract address
- `ASSET_ADDRESS`: Token address for the vault
- `AGENT_ADDRESS`: AI Agent address
- `MANAGER_CHAIN_ID`: Wanchain chain ID (888 for mainnet)
- `VAULT_ADDRESS`: Deployed Vault proxy address (for adapter deployment)
- `AAVE_POOL_ADDRESS`: Aave V3 Pool address (chain-specific)
- `A_TOKEN_ADDRESS`: Corresponding aToken address (chain-specific)

## Core Contract Architecture

### YBToken.sol
**Location:** `src/YBToken.sol`

Simple ERC20 receipt token representing user shares in the protocol. One per asset type (e.g., ybUSDT, ybUSDC).

**Key Properties:**
- `manager` (immutable): Only the Manager contract can mint/burn
- `_decimals` (immutable): Matches the underlying asset's decimals
- Standard ERC20 with `mint()` and `burn()` restricted to Manager

### Manager.sol
**Location:** `src/Manager.sol`

The Manager maintains the global ledger on Wanchain Hub using the ybToken model. Key responsibilities:
- Mint ybTokens on deposit (exchange rate based)
- Burn ybTokens on withdrawal and route WITHDRAW messages to Vaults
- Update `totalUnderlyingAssets` on profit reports (exchange rate rises automatically)
- Handle `WITHDRAW_FAILED` by re-minting ybTokens to users
- Manage vault whitelist and ybToken creation

**Exchange Rate Model:**
```
exchangeRate = totalUnderlyingAssets / ybToken.totalSupply()

Deposit:  ybAmount = depositAmount × totalSupply / totalUnderlying (1:1 for first deposit)
Withdraw: underlyingAmount = ybAmount × totalUnderlying / totalSupply
Profit:   totalUnderlyingAssets += profit → exchange rate rises automatically
```

**Critical State Variables:**
- `ybTokens`: Mapping of assetId → YBToken contract
- `totalUnderlyingAssets`: Total underlying across all vaults per asset (drives exchange rate)
- `vaultTrackedBalance`: Per-vault tracked balance for withdrawal routing
- `vaultList`: Array of VaultInfo for iterating vaults by asset

**Withdrawal Routing:**
- `targetChainId > 0`: Route to specific chain's vault (reverts if insufficient tracked balance)
- `targetChainId = 0`: Auto-select using greedy algorithm (largest balance first, may split across multiple vaults)

### Vault.sol
**Location:** `src/Vault.sol`

The Vault is the sole custodian of user funds on each chain. Key responsibilities:
- User deposits (sends DEPOSIT message to Manager)
- Auto-processes withdrawals triggered by Manager's WITHDRAW messages
- Strategy execution through whitelisted adapters
- Cross-chain fund bridging via bridge adapters
- Profit reporting to Manager
- UUPS upgradeable proxy pattern

**Withdrawal Auto-Processing:**
When receiving a WITHDRAW message from Manager:
1. Check idle balance → sufficient → transfer to user
2. Insufficient → call `_withdrawFromAdapters()` to auto-recover from all DeFi protocols
3. Transfer to user (full or partial)
4. If partial/failed → send WITHDRAW_FAILED message back to Manager with proportional `ybRefundAmount`

**Critical State Variables:**
- `lastReportedAssets`: Baseline for profit calculation
- `approvedAdapters`: Whitelist of DeFi protocol adapters
- `_adapterSet`: EnumerableSet for iterating adapters during auto-recovery
- `pendingBridges`: Expected amounts for incoming cross-chain transfers

**Access Control:**
- `owner`: Can manage adapters, pause, and upgrade
- `agent`: Can execute strategies, harvest, bridge funds, and report profits
- `onlyAgent` functions: Users cannot directly call, owner can override for emergency

### Adapters

**BaseAdapter.sol** (`src/adapters/BaseAdapter.sol`):
Template for all DeFi protocol adapters. Enforces:
- Only Vault can call adapter functions
- Funds can only flow: Vault → Adapter → DeFi → Vault
- All yield-bearing tokens (e.g., aTokens) must accrue to Vault

**Concrete Adapters:**
- `AaveAdapter.sol`: Integrates with Aave V3 lending protocol
- `CompoundV3Adapter.sol`: Integrates with Compound V3 (Comet) protocol
- `WanLendAdapter.sol`: Integrates with WanLend (Compound V2 fork)
- `BenqAdapter.sol`: Integrates with BENQ lending platform (Compound V2 fork)
- `WanBridgeAdapter.sol`: Cross-chain bridge operations via Wanchain

**Security Pattern:**
```solidity
// In AaveAdapter._deposit()
IAavePool(_AAVE_POOL).supply(
    asset(),
    amount,
    vault(),  // ← Forces onBehalfOf to be Vault, not Adapter
    0
);
```

This ensures the Vault receives aTokens directly, preventing adapters from holding user funds.

### Create2Deployer.sol
**Location:** `src/Create2Deployer.sol`

Deterministic deployment utility to ensure Vault contracts have identical addresses across all EVM chains. Critical for cross-chain message routing.

## Cross-Chain Message Flow

The protocol uses Wanchain XPort for cross-chain messaging:

1. **DEPOSIT**: Vault → Manager (notify new deposit, triggers ybToken minting)
2. **WITHDRAW**: Manager → Vault (instruct vault to transfer tokens to user)
3. **WITHDRAW_FAILED**: Vault → Manager (report failed withdrawal, triggers ybToken re-mint)
4. **PROFIT_REPORT**: Vault → Manager (report yield earned, increases exchange rate)
5. **BRIDGE_NOTIFY**: Vault → Vault (notify cross-chain fund transfer with expected amount)

**Message Types:** See `src/libraries/MessageTypes.sol`

## Important Security Mechanisms

1. **Fund Closed-Loop Enforcement**: All DeFi interactions go through adapters that ensure funds return to Vault
2. **Whitelist System**: Both Vault and Manager maintain approved whitelists
3. **Agent Permission Minimization**: Agent can only execute strategies, not configure or withdraw
4. **Withdrawal Failure Safety**: WITHDRAW_FAILED message carries `ybRefundAmount` for exact token restoration
5. **Bridge Amount Verification**: Cross-chain messages declare expected amounts; contracts verify actual receipt
6. **UUPS Upgradeability**: Allows bug fixes and improvements while maintaining state
7. **Automatic Fund Recovery**: Vault auto-withdraws from DeFi adapters when idle balance is insufficient for withdrawals

## Development Notes

### Testing Patterns
- Tests use mock contracts (`MockERC20`, `MockXPort`, `MockAdapter`) in `test/*.t.sol`
- Vault tests verify withdrawal auto-processing and adapter recovery
- Manager tests verify ybToken exchange rate math, withdrawal routing, and failure refunds
- YBToken tests verify mint/burn access control
- Fuzz tests cover deposit/withdraw sequences and exchange rate calculations

### Test Files
- `test/YBToken.t.sol`: YBToken mint/burn/access control tests
- `test/Manager.t.sol`: Deposit, profit, withdrawal, exchange rate, fuzz tests
- `test/Vault.t.sol`: Deposit, withdrawal auto-processing, strategy, bridge tests
- `test/WithdrawRejection.t.sol`: Withdrawal failure and ybToken refund scenarios
- `test/AaveAdapter.t.sol`, `test/CompoundV3Adapter.t.sol`, `test/BenqAdapter.t.sol`: Adapter tests
- `test/Create2Deployer.t.sol`: Deterministic deployment tests

### Gas Optimization
- Uses `EnumerableSet` for adapter iteration (efficient add/remove)
- Immutable variables for `vault`, `asset` addresses in adapters
- Batch operations supported (e.g., `registerVaults`)
- Events use indexed parameters for efficient querying
- Greedy withdrawal routing minimizes cross-chain messages

### Upgradeability
Contracts use OpenZeppelin's UUPS proxy pattern:
- Implementation contract has upgrade logic via `_authorizeUpgrade`
- Only owner can upgrade
- Must maintain storage layout compatibility across upgrades
- New state variables must be appended, never inserted

### Solidity Version and Compilation
- Solidity: `^0.8.23`
- Optimizer: enabled with 200 runs
- Via-IR: enabled for better optimization
- EVM version: London

## Common Workflows

### User Deposit Flow
1. User calls `vault.deposit(amount)` on any chain
2. Vault receives tokens, updates `lastReportedAssets`
3. Vault sends DEPOSIT message to Manager via XPort
4. Manager calculates ybAmount based on current exchange rate
5. Manager mints ybTokens to user, updates `totalUnderlyingAssets` and `vaultTrackedBalance`

### Strategy Execution Flow
1. Agent calls `vault.depositToStrategy(adapter, amount, data)`
2. Vault verifies adapter is whitelisted
3. Vault approves and calls `adapter.deposit()`
4. Adapter interacts with DeFi protocol (e.g., Aave)
5. Yield tokens accrue to Vault
6. Agent calls `vault.reportProfit()` to notify Manager
7. Manager updates `totalUnderlyingAssets += profit` → exchange rate rises

### Withdrawal Flow
1. User calls `manager.withdraw(assetId, ybAmount, targetChainId)` on Wanchain
2. Manager burns ybTokens, calculates underlying amount
3. Manager routes WITHDRAW message(s) to target Vault(s)
4. Vault receives WITHDRAW message → checks idle balance
5. If insufficient, Vault auto-recovers from DeFi adapters
6. Vault transfers tokens to user (full or partial)
7. If partial/failed, Vault sends WITHDRAW_FAILED → Manager re-mints ybTokens

### Cross-Chain Fund Rebalancing
1. Agent calls `vault.bridgeOut(bridgeAdapter, amount, toChainId)` on source chain
2. Vault calls bridge adapter to transfer assets
3. Vault sends BRIDGE_NOTIFY message to destination Vault with expected amount
4. Agent calls `vault.confirmBridgeIn(bridgeId)` on destination chain
5. Vault verifies actual received amount matches expected

## Architecture Documentation

For detailed architecture diagrams and flow explanations, see `ARCHITECTURE.md` (written in Chinese). Key diagrams include:
- Hub-Spoke system architecture with ybToken
- Class diagrams for contract relationships
- Sequence diagrams for deposit, withdrawal, strategy execution, and bridging flows
- ybToken exchange rate model and reward distribution
- Withdrawal routing and failure handling
- Security mechanism overview
