// SPDX-License-Identifier: MIT
pragma solidity ^0.8.23;

import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import {OwnableUpgradeable} from "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import {PausableUpgradeable} from "@openzeppelin/contracts-upgradeable/security/PausableUpgradeable.sol";
import {ReentrancyGuardUpgradeable} from "@openzeppelin/contracts-upgradeable/security/ReentrancyGuardUpgradeable.sol";
import {EnumerableSet} from "@openzeppelin/contracts/utils/structs/EnumerableSet.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IAdapter} from "./interfaces/IAdapter.sol";
import {IBridgeAdapter} from "./interfaces/IBridgeAdapter.sol";
import {IXPort} from "./interfaces/IXPort.sol";
import {MessageTypes} from "./libraries/MessageTypes.sol";

/**
 * @title Vault
 * @notice Core asset custody contract, the only vault for user funds
 * @dev Uses UUPS proxy pattern for upgradeability
 */
contract Vault is UUPSUpgradeable, OwnableUpgradeable, PausableUpgradeable, ReentrancyGuardUpgradeable {
    using SafeERC20 for IERC20;
    using EnumerableSet for EnumerableSet.AddressSet;

    // ============ State Variables ============

    /// @notice Managed asset token address
    address public asset;

    /// @notice XPort cross-chain bridge address
    address public xPort;

    /// @notice Manager contract address (on Wanchain)
    address public manager;

    /// @notice Manager chain ID
    uint256 public managerChainId;

    /// @notice AI Agent address
    address public agent;

    /// @notice Gas limit for cross-chain messages
    uint256 public gasLimit;

    /// @notice Approved adapter whitelist
    mapping(address => bool) public approvedAdapters;

    /// @notice Registered Vault addresses on other chains
    mapping(uint256 => address) public vaultOnChain;

    /// @notice Last reported total assets
    uint256 public lastReportedAssets;

    /// @notice Last report timestamp
    uint256 public lastReportTime;

    /// @notice Pending bridge operations (bridge ID => expected amount)
    mapping(bytes32 => MessageTypes.BridgeNotifyMessage) public pendingBridges;

    /// @notice Approved adapter set for iteration
    EnumerableSet.AddressSet private _adapterSet;

    /// @notice Approved bridge adapter set
    EnumerableSet.AddressSet private _bridgeAdapterSet;

    /// @notice Nonce to prevent bridge ID collisions
    uint256 public bridgeNonce;

    /// @notice Flag to indicate if asset is set
    bool public isAssetSet;

    // ============ Events ============

    event AssetSet(address indexed asset);
    event Deposited(address indexed user, uint256 amount, uint256 timestamp);
    event WithdrawalProcessed(address indexed user, uint256 amount, uint256 timestamp);
    event WithdrawalPartial(address indexed user, uint256 requestedAmount, uint256 sentAmount, uint256 failedAmount, uint256 timestamp);
    event WithdrawalFailed(address indexed user, uint256 amount, string reason, uint256 timestamp);
    event StrategyDeposited(address indexed adapter, uint256 amount, bytes data);
    event StrategyWithdrawn(address indexed adapter, uint256 amount, bytes data);
    event StrategyHarvested(address indexed adapter, uint256 harvested);
    event AdapterAdded(address indexed adapter);
    event AdapterRemoved(address indexed adapter);
    event BridgeAdapterAdded(address indexed adapter);
    event BridgeAdapterRemoved(address indexed adapter);
    event AgentUpdated(address indexed oldAgent, address indexed newAgent);
    event GasLimitUpdated(uint256 oldGasLimit, uint256 newGasLimit);
    event ProfitReported(uint256 totalAssets, uint256 profit, uint256 loss, uint256 duration, uint256 timestamp);
    event BridgedOut(bytes32 indexed bridgeId, address indexed bridgeAdapter, uint256 amount, uint256 expectedReceiveAmount, uint256 toChainId, address toVault, uint256 timestamp);
    event BridgedIn(bytes32 indexed bridgeId, uint256 expectedAmount, uint256 actualAmount, uint256 fee, uint256 timestamp);
    event VaultRegistered(uint256 indexed chainId, address vaultAddress);

    // ============ Modifiers ============

    modifier onlyAgent() {
        require(msg.sender == agent  || msg.sender == owner(), "Vault: caller is not agent or owner");
        _;
    }

    modifier onlyXPort() {
        require(msg.sender == xPort, "Vault: caller is not XPort");
        _;
    }

    // ============ Initialization ============

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    /**
     * @notice Initialize Vault contract
     */
    function initialize(
        address _initialOwner,
        address _xPort,
        address _manager,
        uint256 _managerChainId,
        address _agent
    ) external initializer {
        require(_initialOwner != address(0), "Vault: invalid owner");
        require(_xPort != address(0), "Vault: invalid xPort");
        require(_manager != address(0), "Vault: invalid manager");
        require(_agent != address(0), "Vault: invalid agent");

        __UUPSUpgradeable_init();
        __Ownable_init_unchained();
        __Pausable_init();
        __ReentrancyGuard_init();

        _transferOwnership(_initialOwner);

        xPort = _xPort;
        manager = _manager;
        managerChainId = _managerChainId;
        agent = _agent;
        gasLimit = 2000000;
    }

    // ============ User Operations ============

    /**
     * @notice User deposit
     */
    function deposit(uint256 amount) external payable nonReentrant whenNotPaused {
        require(amount > 0, "Vault: amount must be greater than 0");
        require(isAssetSet, "Vault: asset not set");
        
        lastReportedAssets += amount;

        if (asset == address(0)) {
            require(msg.value == amount, "Vault: msg.value must match amount");
        } else {
            require(msg.value == 0, "Vault: msg.value must be 0 for ERC20");
            IERC20(asset).safeTransferFrom(msg.sender, address(this), amount);
        }

        emit Deposited(msg.sender, amount, block.timestamp);
        _sendDepositMessage(msg.sender, amount);
    }

    /**
     * @notice Deposit on behalf of another user
     */
    function depositFor(address user, uint256 amount) external payable nonReentrant whenNotPaused {
        require(amount > 0, "Vault: amount must be greater than 0");
        require(user != address(0), "Vault: invalid user address");
        require(isAssetSet, "Vault: asset not set");
        
        lastReportedAssets += amount;

        if (asset == address(0)) {
            require(msg.value == amount, "Vault: msg.value must match amount");
        } else {
            require(msg.value == 0, "Vault: msg.value must be 0 for ERC20");
            IERC20(asset).safeTransferFrom(msg.sender, address(this), amount);
        }

        emit Deposited(user, amount, block.timestamp);
        _sendDepositMessage(user, amount);
    }

    // ============ Agent Operations ============

    /**
     * @notice Deposit assets to DeFi strategy (only callable by Agent)
     */
    function depositToStrategy(
        address adapter,
        uint256 amount,
        bytes calldata data
    ) external payable onlyAgent nonReentrant whenNotPaused {
        require(approvedAdapters[adapter], "Vault: adapter not approved");
        require(amount > 0, "Vault: amount must be greater than 0");
        require(isAssetSet, "Vault: asset not set");

        uint256 valueToSend = msg.value;
        if (asset == address(0)) {
            require(address(this).balance >= amount, "Vault: insufficient balance");
            valueToSend = amount;
        } else {
            uint256 availableBalance = IERC20(asset).balanceOf(address(this));
            require(availableBalance >= amount, "Vault: insufficient balance");
            IERC20(asset).forceApprove(adapter, amount);
        }

        bool success = IAdapter(adapter).deposit{value: valueToSend}(amount, data);
        require(success, "Vault: deposit failed");

        if (asset != address(0)) {
            IERC20(asset).forceApprove(adapter, 0);
        }

        emit StrategyDeposited(adapter, amount, data);
    }

    /**
     * @notice Withdraw assets from DeFi strategy (only callable by Agent)
     */
    function withdrawFromStrategy(
        address adapter,
        uint256 amount,
        bytes calldata data
    ) external onlyAgent nonReentrant whenNotPaused {
        require(approvedAdapters[adapter], "Vault: adapter not approved");
        require(amount > 0, "Vault: amount must be greater than 0");

        address receiptToken = IAdapter(adapter).getReceiptToken();
        if (receiptToken != address(0)) {
            IERC20(receiptToken).forceApprove(adapter, type(uint256).max);
        }

        bool success = IAdapter(adapter).withdraw(amount, data);
        require(success, "Vault: withdraw failed");

        if (receiptToken != address(0)) {
            IERC20(receiptToken).forceApprove(adapter, 0);
        }

        emit StrategyWithdrawn(adapter, amount, data);
    }

    /**
     * @notice Harvest yield from DeFi strategy (only callable by Agent)
     */
    function harvestStrategy(
        address adapter
    ) external onlyAgent nonReentrant whenNotPaused returns (uint256 harvested) {
        require(approvedAdapters[adapter], "Vault: adapter not approved");
        harvested = IAdapter(adapter).harvest();
        emit StrategyHarvested(adapter, harvested);
    }

    /**
     * @notice Report profit or loss (only callable by Agent)
     */
    function reportProfit() external onlyAgent whenNotPaused {
        uint256 currentAssets = _calculateTotalAssets();
        uint256 currentTime = block.timestamp;

        uint256 profit = 0;
        uint256 loss = 0;
        uint256 duration = 0;

        if (lastReportTime > 0) {
            if (currentAssets > lastReportedAssets) {
                profit = currentAssets - lastReportedAssets;
            } else if (currentAssets < lastReportedAssets) {
                loss = lastReportedAssets - currentAssets;
            }
            duration = currentTime - lastReportTime;
        }

        lastReportedAssets = currentAssets;
        lastReportTime = currentTime;

        emit ProfitReported(currentAssets, profit, loss, duration, block.timestamp);
        _sendProfitReportMessage(currentAssets, profit, loss, duration);
    }

    /**
     * @notice Bridge assets to another chain
     */
    function bridgeOut(
        address bridgeAdapter,
        uint256 amount,
        uint256 toChainId,
        uint256 expectedReceiveAmount,
        bytes calldata data
    ) external payable onlyAgent nonReentrant whenNotPaused {
        require(_bridgeAdapterSet.contains(bridgeAdapter), "Vault: bridge adapter not approved");
        require(amount > 0, "Vault: amount must be greater than 0");
        require(expectedReceiveAmount <= amount, "Vault: expected receive amount exceeds sent amount");
        require(isAssetSet, "Vault: asset not set");

        address toVault = vaultOnChain[toChainId];
        if (toVault == address(0)) {
            toVault = address(this);
        }

        uint256 valueToSend = msg.value;
        if (asset == address(0)) {
            require(address(this).balance - msg.value >= amount, "Vault: insufficient balance");
            valueToSend = amount + msg.value;
        } else {
            uint256 availableBalance = IERC20(asset).balanceOf(address(this));
            require(availableBalance >= amount, "Vault: insufficient balance");
            IERC20(asset).forceApprove(bridgeAdapter, amount);
        }

        bool success = IBridgeAdapter(bridgeAdapter).bridge{value: valueToSend}(
            asset, amount, toChainId, toVault, data
        );
        require(success, "Vault: bridge failed");

        if (asset != address(0)) {
            IERC20(asset).forceApprove(bridgeAdapter, 0);
        }

        lastReportedAssets -= amount;

        bridgeNonce++;
        bytes32 bridgeId = keccak256(abi.encodePacked(
            block.chainid, toChainId, address(this), toVault, amount, block.timestamp, bridgeNonce
        ));

        emit BridgedOut(bridgeId, bridgeAdapter, amount, expectedReceiveAmount, toChainId, toVault, block.timestamp);
        _sendBridgeNotifyMessage(bridgeId, toChainId, toVault, amount, expectedReceiveAmount);
        _sendSyncBalanceMessage(false, amount);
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
        require(data.length >= 32, "Vault: invalid message data");
        MessageTypes.MessageType msgType = MessageTypes.MessageType(uint8(uint256(bytes32(data[0:32]))));

        if (msgType == MessageTypes.MessageType.WITHDRAW) {
            // Only accept WITHDRAW from Manager
            require(fromChainId == managerChainId, "Vault: invalid source chain");
            require(from == manager, "Vault: invalid source address");
            _handleWithdraw(data);
        } else if (msgType == MessageTypes.MessageType.BRIDGE_NOTIFY) {
            // Accept BRIDGE_NOTIFY from other Vaults
            require(vaultOnChain[fromChainId] == from || from == address(this), "Vault: invalid source vault");
            _handleBridgeNotify(data);
        }
    }

    /**
     * @notice Transfer asset to user safely handling both ERC20 and Native Coin
     */
    function _transferAsset(address to, uint256 amount) internal {
        if (asset == address(0)) {
            (bool success, ) = payable(to).call{value: amount}("");
            require(success, "Vault: native transfer failed");
        } else {
            IERC20(asset).safeTransfer(to, amount);
        }
    }

    /**
     * @notice Handle withdrawal message from Manager - auto-process
     */
    function _handleWithdraw(bytes calldata message) internal {
        (, MessageTypes.WithdrawMessage memory withdrawMsg) = abi.decode(
            message,
            (MessageTypes.MessageType, MessageTypes.WithdrawMessage)
        );

        uint256 requestedAmount = withdrawMsg.amount;
        uint256 idleBalance = _getVaultBalance();

        if (idleBalance >= requestedAmount) {
            // Sufficient idle balance - transfer directly
            lastReportedAssets -= requestedAmount;
            _transferAsset(withdrawMsg.user, requestedAmount);
            emit WithdrawalProcessed(withdrawMsg.user, requestedAmount, block.timestamp);
        } else {
            // Insufficient idle - try to recover from adapters
            uint256 needed = requestedAmount - idleBalance;
            uint256 recovered = _withdrawFromAdapters(needed);
            uint256 totalAvailable = idleBalance + recovered;

            if (totalAvailable >= requestedAmount) {
                // Fully recovered
                lastReportedAssets -= requestedAmount;
                _transferAsset(withdrawMsg.user, requestedAmount);
                emit WithdrawalProcessed(withdrawMsg.user, requestedAmount, block.timestamp);
            } else if (totalAvailable > 0) {
                // Partial - send what we have, report failure for remainder
                lastReportedAssets -= totalAvailable;
                _transferAsset(withdrawMsg.user, totalAvailable);

                uint256 failedAmount = requestedAmount - totalAvailable;
                // Calculate proportional ybRefundAmount
                uint256 ybRefund = (withdrawMsg.ybRefundAmount * failedAmount) / requestedAmount;

                emit WithdrawalPartial(withdrawMsg.user, requestedAmount, totalAvailable, failedAmount, block.timestamp);
                _sendWithdrawFailedMessage(withdrawMsg.user, ybRefund, failedAmount, "Insufficient vault liquidity");
            } else {
                // Nothing available
                emit WithdrawalFailed(withdrawMsg.user, requestedAmount, "No liquidity", block.timestamp);
                _sendWithdrawFailedMessage(withdrawMsg.user, withdrawMsg.ybRefundAmount, requestedAmount, "No liquidity");
            }
        }
    }

    /**
     * @notice Withdraw from adapters to recover needed funds
     * @return recovered Total amount recovered from adapters
     */
    function _withdrawFromAdapters(uint256 needed) internal returns (uint256 recovered) {
        uint256 length = _adapterSet.length();
        for (uint256 i = 0; i < length && recovered < needed; i++) {
            address adapter = _adapterSet.at(i);
            uint256 adapterBalance = IAdapter(adapter).totalAssets(address(this));
            if (adapterBalance == 0) continue;

            uint256 toWithdraw = needed - recovered;
            if (toWithdraw > adapterBalance) {
                toWithdraw = adapterBalance;
            }

            // Approve receipt token if needed
            address receiptToken = IAdapter(adapter).getReceiptToken();
            if (receiptToken != address(0)) {
                IERC20(receiptToken).forceApprove(adapter, type(uint256).max);
            }

            uint256 balBefore = _getVaultBalance();
            try IAdapter(adapter).withdraw(toWithdraw, "") returns (bool success) {
                if (success) {
                    uint256 balAfter = _getVaultBalance();
                    if (balAfter > balBefore) {
                        recovered += (balAfter - balBefore);
                    }
                }
            } catch {
                // Skip failed adapter
            }

            if (receiptToken != address(0)) {
                IERC20(receiptToken).forceApprove(adapter, 0);
            }
        }
    }

    /**
     * @notice Handle bridge notification from source vault
     */
    function _handleBridgeNotify(bytes calldata message) internal {
        (, MessageTypes.BridgeNotifyMessage memory bridgeMsg) = abi.decode(
            message,
            (MessageTypes.MessageType, MessageTypes.BridgeNotifyMessage)
        );

        require(pendingBridges[bridgeMsg.bridgeId].sentAmount == 0, "Vault: bridge already notified");
        require(bridgeMsg.sentAmount >= bridgeMsg.expectedAmount, "Vault: invalid amounts in message");

        pendingBridges[bridgeMsg.bridgeId] = bridgeMsg;
    }

    /**
     * @notice Confirm bridge in operation (called by Agent after verifying asset arrival)
     */
    function confirmBridgeIn(
        bytes32 bridgeId
    ) external onlyAgent nonReentrant {
        MessageTypes.BridgeNotifyMessage memory bridgeMsg = pendingBridges[bridgeId];
        require(bridgeMsg.sentAmount > 0, "Vault: bridge not notified or already confirmed");

        uint256 currentBalance = _getVaultBalance();
        require(currentBalance >= lastReportedAssets, "Vault: balance less than reported assets");
        uint256 actualReceived = currentBalance - lastReportedAssets;

        require(
            actualReceived >= bridgeMsg.expectedAmount,
            "Vault: received amount does not match expected"
        );

        delete pendingBridges[bridgeId];
        lastReportedAssets += actualReceived;

        uint256 fee = bridgeMsg.sentAmount > actualReceived ? bridgeMsg.sentAmount - actualReceived : 0;
        emit BridgedIn(bridgeId, bridgeMsg.expectedAmount, actualReceived, fee, block.timestamp);
        _sendSyncBalanceMessage(true, actualReceived);
    }

    /**
     * @notice Get vault's current balance (excluding assets in adapters)
     */
    function _getVaultBalance() internal view returns (uint256) {
        if (asset == address(0)) return address(this).balance;
        return IERC20(asset).balanceOf(address(this));
    }

    // ============ Admin Functions ============

    /**
     * @notice Set asset address
     */
    function setAsset(address _asset) external onlyOwner {
        require(!isAssetSet, "Vault: asset already set");
        asset = _asset;
        isAssetSet = true;
        emit AssetSet(_asset);
    }

    function addAdapter(address adapter) external onlyOwner {
        require(adapter != address(0), "Vault: invalid adapter");
        require(!approvedAdapters[adapter], "Vault: adapter already approved");
        approvedAdapters[adapter] = true;
        _adapterSet.add(adapter);
        emit AdapterAdded(adapter);
    }

    function removeAdapter(address adapter) external onlyOwner {
        require(approvedAdapters[adapter], "Vault: adapter not approved");
        approvedAdapters[adapter] = false;
        _adapterSet.remove(adapter);
        emit AdapterRemoved(adapter);
    }

    function addBridgeAdapter(address adapter) external onlyOwner {
        require(adapter != address(0), "Vault: invalid adapter");
        require(!_bridgeAdapterSet.contains(adapter), "Vault: adapter already approved");
        _bridgeAdapterSet.add(adapter);
        emit BridgeAdapterAdded(adapter);
    }

    function removeBridgeAdapter(address adapter) external onlyOwner {
        require(_bridgeAdapterSet.contains(adapter), "Vault: adapter not approved");
        _bridgeAdapterSet.remove(adapter);
        emit BridgeAdapterRemoved(adapter);
    }

    function setAgent(address newAgent) external onlyOwner {
        require(newAgent != address(0), "Vault: invalid agent");
        address oldAgent = agent;
        agent = newAgent;
        emit AgentUpdated(oldAgent, newAgent);
    }

    function setGasLimit(uint256 newGasLimit) external onlyOwner {
        require(newGasLimit > 0, "Vault: invalid gas limit");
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

    function registerVault(uint256 chainId, address vaultAddress) public onlyOwner {
        require(chainId != block.chainid, "Vault: cannot register same chain");
        require(vaultAddress != address(0), "Vault: invalid vault address");
        vaultOnChain[chainId] = vaultAddress;
        emit VaultRegistered(chainId, vaultAddress);
    }

    function registerVaults(uint256[] calldata chainIds, address[] calldata vaultAddresses) external onlyOwner {
        require(chainIds.length == vaultAddresses.length, "Vault: mismatched chain IDs and vault addresses");
        for (uint256 i = 0; i < chainIds.length; i++) {
            registerVault(chainIds[i], vaultAddresses[i]);
        }
    }

    function unregisterVault(uint256 chainId) external onlyOwner {
        require(chainId != block.chainid, "Vault: cannot unregister same chain");
        require(vaultOnChain[chainId] != address(0), "Vault: vault not registered");
        delete vaultOnChain[chainId];
        emit VaultRegistered(chainId, address(0));
    }

    // ============ Internal Functions ============

    function _sendDepositMessage(address user, uint256 amount) internal {
        bytes memory message = MessageTypes.encodeDeposit(user, amount, asset);
        IXPort(xPort).dispatchMessageV2(managerChainId, manager, gasLimit, message);
    }

    function _sendProfitReportMessage(
        uint256 _totalAssets,
        uint256 _profit,
        uint256 _loss,
        uint256 _duration
    ) internal {
        bytes memory message = MessageTypes.encodeProfitReport(_totalAssets, _profit, _loss, _duration);
        IXPort(xPort).dispatchMessageV2(managerChainId, manager, gasLimit, message);
    }

    function _sendBridgeNotifyMessage(
        bytes32 bridgeId,
        uint256 toChainId,
        address toVault,
        uint256 sentAmount,
        uint256 expectedReceiveAmount
    ) internal {
        bytes memory message = MessageTypes.encodeBridgeNotify(
            bridgeId, block.chainid, sentAmount, expectedReceiveAmount, asset
        );
        IXPort(xPort).dispatchMessageV2(toChainId, toVault, gasLimit, message);
    }

    function _sendSyncBalanceMessage(bool isIncrease, uint256 amount) internal {
        bytes memory message = MessageTypes.encodeSyncBalance(isIncrease, amount, asset);
        IXPort(xPort).dispatchMessageV2(managerChainId, manager, gasLimit, message);
    }

    function _sendWithdrawFailedMessage(
        address user,
        uint256 ybRefundAmount,
        uint256 failedAmount,
        string memory reason
    ) internal {
        bytes memory message = MessageTypes.encodeWithdrawFailed(user, ybRefundAmount, failedAmount, reason, asset);
        IXPort(xPort).dispatchMessageV2(managerChainId, manager, gasLimit, message);
    }

    /**
     * @notice Calculate total assets (local balance + assets in all adapters)
     */
    function _calculateTotalAssets() internal view returns (uint256) {
        uint256 total = _getVaultBalance();
        uint256 length = _adapterSet.length();
        for (uint256 i = 0; i < length; i++) {
            address adpt = _adapterSet.at(i);
            try IAdapter(adpt).totalAssets(address(this)) returns (uint256 adapterAssets) {
                total += adapterAssets;
            } catch {
                continue;
            }
        }
        return total;
    }

    function _authorizeUpgrade(address newImplementation) internal override onlyOwner {}

    receive() external payable {}

    // ============ View Functions ============

    function totalAssets() external view returns (uint256) {
        return _calculateTotalAssets();
    }

    function currentProfit() external view returns (uint256) {
        uint256 currentAssets = _calculateTotalAssets();
        if (currentAssets > lastReportedAssets) {
            return currentAssets - lastReportedAssets;
        }
        return 0;
    }

    function adapterCount() external view returns (uint256) {
        return _adapterSet.length();
    }

    function adapterAt(uint256 index) external view returns (address) {
        return _adapterSet.at(index);
    }

    function getAllAdapters() external view returns (address[] memory) {
        uint256 length = _adapterSet.length();
        address[] memory adapters = new address[](length);
        for (uint256 i = 0; i < length; i++) {
            adapters[i] = _adapterSet.at(i);
        }
        return adapters;
    }

    function bridgeAdapterCount() external view returns (uint256) {
        return _bridgeAdapterSet.length();
    }

    function bridgeAdapterAt(uint256 index) external view returns (address) {
        return _bridgeAdapterSet.at(index);
    }

    function getAllBridgeAdapters() external view returns (address[] memory) {
        uint256 length = _bridgeAdapterSet.length();
        address[] memory adapters = new address[](length);
        for (uint256 i = 0; i < length; i++) {
            adapters[i] = _bridgeAdapterSet.at(i);
        }
        return adapters;
    }
}
