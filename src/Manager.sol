// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import {OwnableUpgradeable} from "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import {PausableUpgradeable} from "@openzeppelin/contracts-upgradeable/security/PausableUpgradeable.sol";
import {ReentrancyGuardUpgradeable} from "@openzeppelin/contracts-upgradeable/security/ReentrancyGuardUpgradeable.sol";
import {EnumerableSet} from "@openzeppelin/contracts/utils/structs/EnumerableSet.sol";
import {IXPort} from "./interfaces/IXPort.sol";
import {MessageTypes} from "./libraries/MessageTypes.sol";
import {YBToken} from "./YBToken.sol";

/**
 * @title Manager
 * @notice Global ledger center using ybToken receipt token model for reward distribution
 * @dev Deployed on Wanchain as Hub to manage Vaults on all Spoke chains
 */
contract Manager is UUPSUpgradeable, OwnableUpgradeable, PausableUpgradeable, ReentrancyGuardUpgradeable {
    using EnumerableSet for EnumerableSet.Bytes32Set;

    // ============ State Variables ============

    /// @notice XPort cross-chain bridge address
    address public xPort;

    /// @notice Gas limit for cross-chain messages
    uint256 public gasLimit;

    /// @notice All registered asset IDs
    EnumerableSet.Bytes32Set private _assetIds;

    /// @notice Asset information registry
    mapping(bytes32 => AssetInfo) public assetRegistry;

    /// @notice Chain-specific asset address to unified asset ID
    mapping(uint256 => mapping(address => bytes32)) public assetToId; // chainId => asset => assetId

    /// @notice Total assets of Vaults on each chain
    mapping(uint256 => mapping(address => uint256)) public vaultAssets; // chainId => vault => totalAssets

    /// @notice Cumulative profit of Vaults on each chain
    mapping(uint256 => mapping(address => uint256)) public vaultCumulativeProfit;

    /// @notice Approved Vault whitelist
    mapping(uint256 => mapping(address => bool)) public approvedVaults; // chainId => vault => approved

    /// @notice Vault to asset mapping
    mapping(uint256 => mapping(address => address)) public vaultAssetMapping; // chainId => vault => asset

    /// @notice ybToken for each asset
    mapping(bytes32 => YBToken) public ybTokens; // assetId => ybToken

    /// @notice Total underlying assets across all vaults per asset
    mapping(bytes32 => uint256) public totalUnderlyingAssets; // assetId => total

    /// @notice Tracked balance per vault (for withdrawal routing)
    mapping(uint256 => mapping(address => uint256)) public vaultTrackedBalance; // chainId => vault => tracked balance

    /// @notice Vault info structure
    struct VaultInfo {
        uint256 chainId;
        address vault;
        bytes32 assetId;
    }

    /// @notice List of all registered vaults
    VaultInfo[] public vaultList;

    /// @notice Index of vault in vaultList (1-indexed, 0 means not present)
    mapping(uint256 => mapping(address => uint256)) public vaultListIndex;

    // ============ Data Structures ============

    struct AssetInfo {
        string symbol;      // Asset symbol (e.g., "USDT", "USDC")
        uint8 decimals;     // Asset decimals
        bool registered;    // Registration status
    }

    // ============ Events ============

    event AssetRegistered(bytes32 indexed assetId, string symbol, uint8 decimals);
    event YBTokenCreated(bytes32 indexed assetId, address indexed ybToken);
    event DepositProcessed(address indexed user, bytes32 indexed assetId, uint256 amount, uint256 ybMinted, uint256 chainId);
    event WithdrawInitiated(address indexed user, bytes32 indexed assetId, uint256 ybBurned, uint256 underlyingAmount, uint256 targetChainId);
    event WithdrawRouted(address indexed user, uint256 indexed targetChainId, address indexed vault, uint256 amount);
    event WithdrawFailed(address indexed user, bytes32 indexed assetId, uint256 ybRefunded, uint256 failedAmount, string reason);
    event ProfitReportReceived(uint256 indexed chainId, address indexed vault, uint256 totalAssets, uint256 profit, uint256 loss, uint256 duration);
    event SyncBalanceProcessed(uint256 indexed chainId, address indexed vault, bool isIncrease, uint256 amount);
    event VaultAdded(uint256 indexed chainId, address indexed vault, bytes32 indexed assetId);
    event VaultRemoved(uint256 indexed chainId, address indexed vault);
    event GasLimitUpdated(uint256 oldGasLimit, uint256 newGasLimit);
    event VaultTrackedBalanceAdjusted(uint256 indexed chainId, address indexed vault, uint256 oldBalance, uint256 newBalance);

    // ============ Modifiers ============

    modifier onlyXPort() {
        require(msg.sender == xPort, "Manager: caller is not XPort");
        _;
    }

    // ============ Initialization ============

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    /**
     * @notice Initialize Manager contract
     * @param _xPort XPort cross-chain bridge address
     */
    function initialize(address _xPort) external initializer {
        require(_xPort != address(0), "Manager: invalid xPort");

        __UUPSUpgradeable_init();
        __Ownable_init();
        __Pausable_init();
        __ReentrancyGuard_init();

        xPort = _xPort;
        gasLimit = 2000000;
    }

    // ============ Cross-chain Message Handling ============

    /**
     * @dev Handles a message received from the WMB network
     */
    function wmbReceive(
        bytes calldata data,
        bytes32 /*messageId*/,
        uint256 fromChainId,
        address from
    ) external onlyXPort nonReentrant whenNotPaused {
        require(data.length >= 32, "Manager: invalid message data");
        MessageTypes.MessageType msgType = MessageTypes.MessageType(uint8(uint256(bytes32(data[0:32]))));

        // Always allow withdraw failed messages even if vault was removed, to ensure refunds
        if (msgType == MessageTypes.MessageType.WITHDRAW_FAILED) {
            _handleWithdrawFailed(fromChainId, from, data);
            return;
        }

        require(approvedVaults[fromChainId][from], "Manager: vault not approved");

        if (msgType == MessageTypes.MessageType.DEPOSIT) {
            _handleDeposit(fromChainId, from, data);
        } else if (msgType == MessageTypes.MessageType.PROFIT_REPORT) {
            _handleProfitReport(fromChainId, from, data);
        } else if (msgType == MessageTypes.MessageType.SYNC_BALANCE) {
            _handleSyncBalance(fromChainId, from, data);
        }
    }

    // ============ User Functions ============

    /**
     * @notice Withdraw underlying assets by burning ybTokens
     * @param assetId Unified asset ID
     * @param ybAmount Amount of ybTokens to burn
     * @param targetChainId Target chain to withdraw from (0 = auto-select)
     */
    function withdraw(
        bytes32 assetId,
        uint256 ybAmount,
        uint256 targetChainId
    ) external nonReentrant whenNotPaused {
        require(ybAmount > 0, "Manager: amount must be greater than 0");
        require(assetRegistry[assetId].registered, "Manager: asset not registered");

        YBToken ybToken = ybTokens[assetId];
        require(address(ybToken) != address(0), "Manager: ybToken not created");
        require(ybToken.balanceOf(msg.sender) >= ybAmount, "Manager: insufficient ybToken balance");

        // Calculate underlying amount: ybAmount * totalUnderlying / totalSupply
        uint256 totalSupply = ybToken.totalSupply();
        uint256 totalUnderlying = totalUnderlyingAssets[assetId];
        uint256 underlyingAmount = (ybAmount * totalUnderlying) / totalSupply;
        require(underlyingAmount > 0, "Manager: underlying amount is zero");

        // Burn ybTokens
        ybToken.burn(msg.sender, ybAmount);

        // Update total underlying
        totalUnderlyingAssets[assetId] -= underlyingAmount;

        if (targetChainId == 0) {
            // Auto-select: route to vaults with available balance
            _routeWithdrawalAuto(msg.sender, assetId, underlyingAmount, ybAmount);
        } else {
            // Specific chain: route to that chain's vault
            _routeWithdrawalToChain(msg.sender, assetId, underlyingAmount, ybAmount, targetChainId);
        }

        emit WithdrawInitiated(msg.sender, assetId, ybAmount, underlyingAmount, targetChainId);
    }

    // ============ Internal Message Handlers ============

    /**
     * @notice Handle deposit message - mint ybTokens to user
     */
    function _handleDeposit(uint256 fromChainId, address vault, bytes calldata message) internal {
        (, MessageTypes.DepositMessage memory depositMsg) = abi.decode(
            message,
            (MessageTypes.MessageType, MessageTypes.DepositMessage)
        );

        bytes32 assetId = assetToId[fromChainId][depositMsg.asset];
        require(assetId != bytes32(0), "Manager: asset not registered on this chain");

        YBToken ybToken = ybTokens[assetId];
        require(address(ybToken) != address(0), "Manager: ybToken not created");

        // Calculate ybTokens to mint
        uint256 ybAmount;
        uint256 totalSupply = ybToken.totalSupply();
        uint256 totalUnderlying = totalUnderlyingAssets[assetId];

        if (totalSupply == 0) {
            // First deposit mitigate inflation attack
            require(depositMsg.amount > 1000, "Manager: first deposit too small");
            ybToken.mint(address(0x000000000000000000000000000000000000dEaD), 1000);
            ybAmount = depositMsg.amount - 1000;
        } else if (totalUnderlying == 0) {
            // Handle edge case if totalUnderlying falls to 0 but shares exist
            ybAmount = depositMsg.amount;
        } else {
            // ybAmount = depositAmount * totalSupply / totalUnderlying
            ybAmount = (depositMsg.amount * totalSupply) / totalUnderlying;
        }

        require(ybAmount > 0, "Manager: ybToken amount is zero");

        // Mint ybTokens to user
        ybToken.mint(depositMsg.user, ybAmount);

        // Update accounting
        totalUnderlyingAssets[assetId] += depositMsg.amount;
        vaultTrackedBalance[fromChainId][vault] += depositMsg.amount;

        emit DepositProcessed(depositMsg.user, assetId, depositMsg.amount, ybAmount, fromChainId);
    }

    /**
     * @notice Handle profit report - update totalUnderlyingAssets (exchange rate changes)
     */
    function _handleProfitReport(
        uint256 fromChainId,
        address vault,
        bytes calldata message
    ) internal {
        (, MessageTypes.ProfitReportMessage memory profitMsg) = abi.decode(
            message,
            (MessageTypes.MessageType, MessageTypes.ProfitReportMessage)
        );

        // Update Vault total asset value
        vaultAssets[fromChainId][vault] = profitMsg.totalAssets;

        // Accumulate profit
        vaultCumulativeProfit[fromChainId][vault] += profitMsg.profit;

        // Update total underlying assets and vault tracked balance
        address asset = vaultAssetMapping[fromChainId][vault];
        require(asset != address(0), "Manager: vault asset not found");
        bytes32 assetId = assetToId[fromChainId][asset];
        require(assetId != bytes32(0), "Manager: asset not registered");

        if (profitMsg.profit > 0) {
            totalUnderlyingAssets[assetId] += profitMsg.profit;
            vaultTrackedBalance[fromChainId][vault] += profitMsg.profit;
        }

        if (profitMsg.loss > 0) {
            if (totalUnderlyingAssets[assetId] > profitMsg.loss) {
                totalUnderlyingAssets[assetId] -= profitMsg.loss;
            } else {
                totalUnderlyingAssets[assetId] = 0;
            }

            if (vaultTrackedBalance[fromChainId][vault] > profitMsg.loss) {
                vaultTrackedBalance[fromChainId][vault] -= profitMsg.loss;
            } else {
                vaultTrackedBalance[fromChainId][vault] = 0;
            }
        }

        emit ProfitReportReceived(fromChainId, vault, profitMsg.totalAssets, profitMsg.profit, profitMsg.loss, profitMsg.duration);
    }

    /**
     * @notice Handle sync balance from bridging
     */
    function _handleSyncBalance(
        uint256 fromChainId,
        address vault,
        bytes calldata message
    ) internal {
        (, MessageTypes.SyncBalanceMessage memory syncMsg) = abi.decode(
            message,
            (MessageTypes.MessageType, MessageTypes.SyncBalanceMessage)
        );

        if (syncMsg.isIncrease) {
            vaultTrackedBalance[fromChainId][vault] += syncMsg.amount;
        } else {
            if (vaultTrackedBalance[fromChainId][vault] >= syncMsg.amount) {
                vaultTrackedBalance[fromChainId][vault] -= syncMsg.amount;
            } else {
                vaultTrackedBalance[fromChainId][vault] = 0;
            }
        }

        emit SyncBalanceProcessed(fromChainId, vault, syncMsg.isIncrease, syncMsg.amount);
    }

    /**
     * @notice Handle withdrawal failure - re-mint ybTokens to user
     */
    function _handleWithdrawFailed(uint256 fromChainId, address vault, bytes calldata message) internal {
        // Validate that the sender is at least a known vault (even if currently removed)
        require(vaultAssetMapping[fromChainId][vault] != address(0), "Manager: unknown vault");

        (, MessageTypes.WithdrawFailedMessage memory failMsg) = abi.decode(
            message,
            (MessageTypes.MessageType, MessageTypes.WithdrawFailedMessage)
        );

        bytes32 assetId = assetToId[fromChainId][failMsg.asset];
        require(assetId != bytes32(0), "Manager: asset not registered");

        YBToken ybToken = ybTokens[assetId];
        require(address(ybToken) != address(0), "Manager: ybToken not created");

        // Re-mint ybTokens
        ybToken.mint(failMsg.user, failMsg.ybRefundAmount);

        // Restore total underlying and tracked balance
        totalUnderlyingAssets[assetId] += failMsg.failedAmount;
        vaultTrackedBalance[fromChainId][vault] += failMsg.failedAmount;

        emit WithdrawFailed(failMsg.user, assetId, failMsg.ybRefundAmount, failMsg.failedAmount, failMsg.reason);
    }

    // ============ Internal Withdrawal Routing ============

    /**
     * @notice Route withdrawal to a specific chain's vault
     */
    function _routeWithdrawalToChain(
        address user,
        bytes32 assetId,
        uint256 underlyingAmount,
        uint256 ybAmount,
        uint256 targetChainId
    ) internal {
        uint256 length = vaultList.length;
        for (uint256 i = 0; i < length; i++) {
            VaultInfo memory info = vaultList[i];
            if (info.assetId != assetId || info.chainId != targetChainId) continue;

            require(
                vaultTrackedBalance[targetChainId][info.vault] >= underlyingAmount,
                "Manager: insufficient balance on target chain"
            );

            vaultTrackedBalance[targetChainId][info.vault] -= underlyingAmount;

            bytes memory message = MessageTypes.encodeWithdraw(user, underlyingAmount, ybAmount);
            IXPort(xPort).dispatchMessageV2(targetChainId, info.vault, gasLimit, message);

            emit WithdrawRouted(user, targetChainId, info.vault, underlyingAmount);
            return;
        }

        revert("Manager: no vault found on target chain for this asset");
    }

    /**
     * @notice Auto-route withdrawal across vaults (greedy: largest balance first)
     */
    function _routeWithdrawalAuto(
        address user,
        bytes32 assetId,
        uint256 underlyingAmount,
        uint256 totalYbAmount
    ) internal {
        uint256 remaining = underlyingAmount;
        uint256 ybRemaining = totalYbAmount;
        uint256 length = vaultList.length;

        // Collect matching vaults and sort by balance (simple selection for small arrays)
        // For simplicity, we iterate and greedily take from largest first
        while (remaining > 0) {
            // Find vault with largest tracked balance for this asset
            uint256 bestIdx = type(uint256).max;
            uint256 bestBalance = 0;

            for (uint256 i = 0; i < length; i++) {
                VaultInfo memory info = vaultList[i];
                if (info.assetId == assetId) {
                    uint256 bal = vaultTrackedBalance[info.chainId][info.vault];
                    if (bal > bestBalance) {
                        bestBalance = bal;
                        bestIdx = i;
                    }
                }
            }

            require(bestIdx != type(uint256).max && bestBalance > 0, "Manager: insufficient total balance across vaults");

            VaultInfo memory best = vaultList[bestIdx];
            uint256 takeAmount = remaining > bestBalance ? bestBalance : remaining;

            // Calculate proportional ybRefundAmount for this chunk, avoiding rounding loss on final chunk
            uint256 ybRefundForChunk;
            if (takeAmount == remaining) {
                ybRefundForChunk = ybRemaining;
            } else {
                ybRefundForChunk = (totalYbAmount * takeAmount) / underlyingAmount;
                ybRemaining -= ybRefundForChunk;
            }

            // Deduct tracked balance
            vaultTrackedBalance[best.chainId][best.vault] -= takeAmount;

            // Send WITHDRAW message
            bytes memory message = MessageTypes.encodeWithdraw(user, takeAmount, ybRefundForChunk);
            IXPort(xPort).dispatchMessageV2(best.chainId, best.vault, gasLimit, message);

            emit WithdrawRouted(user, best.chainId, best.vault, takeAmount);

            remaining -= takeAmount;
        }
    }

    // ============ Admin Functions ============

    /**
     * @notice Register a new asset with unified ID
     */
    function registerAsset(
        string memory symbol,
        uint8 decimals
    ) external onlyOwner returns (bytes32 assetId) {
        assetId = keccak256(abi.encodePacked(symbol));
        require(!assetRegistry[assetId].registered, "Manager: asset already registered");

        assetRegistry[assetId] = AssetInfo({
            symbol: symbol,
            decimals: decimals,
            registered: true
        });

        _assetIds.add(assetId);

        emit AssetRegistered(assetId, symbol, decimals);
        return assetId;
    }

    /**
     * @notice Create ybToken for an asset
     * @param assetId Unified asset ID (must be registered)
     */
    function createYBToken(bytes32 assetId) external onlyOwner returns (address) {
        AssetInfo memory info = assetRegistry[assetId];
        require(info.registered, "Manager: asset not registered");
        require(address(ybTokens[assetId]) == address(0), "Manager: ybToken already exists");

        string memory name = string(abi.encodePacked("Yield Boost ", info.symbol));
        string memory symbol = string(abi.encodePacked("yb", info.symbol));

        YBToken ybToken = new YBToken(name, symbol, info.decimals, address(this));
        ybTokens[assetId] = ybToken;

        emit YBTokenCreated(assetId, address(ybToken));
        return address(ybToken);
    }

    /**
     * @notice Add Vault to whitelist
     */
    function addVault(
        uint256 chainId,
        address vault,
        address asset,
        bytes32 assetId
    ) external onlyOwner {
        require(vault != address(0), "Manager: invalid vault");
        require(assetRegistry[assetId].registered, "Manager: asset not registered");
        require(!approvedVaults[chainId][vault], "Manager: vault already approved");

        approvedVaults[chainId][vault] = true;
        vaultAssetMapping[chainId][vault] = asset;
        assetToId[chainId][asset] = assetId;

        // Reset tracked balance to avoid stale data from previous registration
        vaultTrackedBalance[chainId][vault] = 0;

        // Add to vault list
        vaultList.push(VaultInfo({
            chainId: chainId,
            vault: vault,
            assetId: assetId
        }));
        vaultListIndex[chainId][vault] = vaultList.length; // store index+1

        emit VaultAdded(chainId, vault, assetId);
    }

    /**
     * @notice Remove Vault from whitelist
     */
    function removeVault(uint256 chainId, address vault) external onlyOwner {
        require(approvedVaults[chainId][vault], "Manager: vault not approved");

        approvedVaults[chainId][vault] = false;
        // Do NOT delete vaultAssetMapping or assetToId so that in-flight withdrawal failures can still map the correct ybToken.
        // delete vaultAssetMapping[chainId][vault];

        // Remove from vault list (swap with last element)
        uint256 idx = vaultListIndex[chainId][vault];
        require(idx > 0, "Manager: vault not in list");
        uint256 lastIdx = vaultList.length - 1;
        if (idx - 1 != lastIdx) {
            VaultInfo memory lastVault = vaultList[lastIdx];
            vaultList[idx - 1] = lastVault;
            vaultListIndex[lastVault.chainId][lastVault.vault] = idx;
        }
        vaultList.pop();
        delete vaultListIndex[chainId][vault];

        emit VaultRemoved(chainId, vault);
    }

    /**
     * @notice Manually adjust vault tracked balance to fix discrepancies
     * @param chainId Chain ID of the vault
     * @param vault Vault address
     * @param newBalance New tracked balance value
     */
    function adjustVaultTrackedBalance(
        uint256 chainId,
        address vault,
        uint256 newBalance
    ) external onlyOwner {
        uint256 oldBalance = vaultTrackedBalance[chainId][vault];
        vaultTrackedBalance[chainId][vault] = newBalance;
        emit VaultTrackedBalanceAdjusted(chainId, vault, oldBalance, newBalance);
    }

    /**
     * @notice Update gas limit for cross-chain messages
     */
    function setGasLimit(uint256 newGasLimit) external onlyOwner {
        require(newGasLimit > 0, "Manager: invalid gas limit");
        uint256 oldGasLimit = gasLimit;
        gasLimit = newGasLimit;
        emit GasLimitUpdated(oldGasLimit, newGasLimit);
    }

    function pause() external onlyOwner {
        _pause();
    }

    function unpause() external onlyOwner {
        _unpause();
    }

    function _authorizeUpgrade(address newImplementation) internal override onlyOwner {}

    // ============ View Functions ============

    /**
     * @notice Get exchange rate: underlying per ybToken (scaled by 1e18)
     */
    function getExchangeRate(bytes32 assetId) external view returns (uint256) {
        YBToken ybToken = ybTokens[assetId];
        if (address(ybToken) == address(0)) return 0;

        uint256 totalSupply = ybToken.totalSupply();
        if (totalSupply == 0) return 1e18; // 1:1 before any deposits

        return (totalUnderlyingAssets[assetId] * 1e18) / totalSupply;
    }

    /**
     * @notice Get user's underlying balance (ybToken balance * exchange rate)
     */
    function getUserUnderlyingBalance(address user, bytes32 assetId) external view returns (uint256) {
        YBToken ybToken = ybTokens[assetId];
        if (address(ybToken) == address(0)) return 0;

        uint256 totalSupply = ybToken.totalSupply();
        if (totalSupply == 0) return 0;

        uint256 userYbBalance = ybToken.balanceOf(user);
        return (userYbBalance * totalUnderlyingAssets[assetId]) / totalSupply;
    }

    /**
     * @notice Get total assets of Vault on specific chain
     */
    function getVaultAssets(uint256 chainId, address vault) external view returns (uint256) {
        return vaultAssets[chainId][vault];
    }

    /**
     * @notice Get total underlying assets for an asset
     */
    function getTotalUnderlyingAssets(bytes32 assetId) external view returns (uint256) {
        return totalUnderlyingAssets[assetId];
    }

    /**
     * @notice Get cumulative profit of Vault on specific chain
     */
    function getVaultCumulativeProfit(uint256 chainId, address vault) external view returns (uint256) {
        return vaultCumulativeProfit[chainId][vault];
    }

    /**
     * @notice Get unified asset ID for a chain-specific asset
     */
    function getAssetId(uint256 chainId, address asset) external view returns (bytes32) {
        return assetToId[chainId][asset];
    }

    /**
     * @notice Get asset information
     */
    function getAssetInfo(bytes32 assetId) external view returns (
        string memory symbol,
        uint8 decimals,
        bool registered
    ) {
        AssetInfo memory info = assetRegistry[assetId];
        return (info.symbol, info.decimals, info.registered);
    }

    /**
     * @notice Get total number of registered assets
     */
    function getAssetCount() external view returns (uint256) {
        return _assetIds.length();
    }

    /**
     * @notice Get asset ID at specific index
     */
    function getAssetIdAt(uint256 index) external view returns (bytes32) {
        return _assetIds.at(index);
    }

    /**
     * @notice Get all registered asset IDs
     */
    function getAllAssetIds() external view returns (bytes32[] memory) {
        uint256 length = _assetIds.length();
        bytes32[] memory assetIds = new bytes32[](length);
        for (uint256 i = 0; i < length; i++) {
            assetIds[i] = _assetIds.at(i);
        }
        return assetIds;
    }

    /**
     * @notice Get total number of registered vaults
     */
    function getVaultListLength() external view returns (uint256) {
        return vaultList.length;
    }
}
