// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";

import {MockZeroExSettlerSlippage} from "./MockZeroExSettler.sol";

interface IERC20Like {
    function transfer(address to, uint256 amount) external returns (bool);
}

/// @notice Settler-shaped fixture that performs real Uni V4 swaps via PoolManager.unlock.
/// @dev Sized just enough to exercise the swap-introspection assertion against a real V4 pool.
///      The test calls queueSwap() with the swap config before invoking execute(), so the
///      fixture controls exactly what hits the pool while still presenting Settler-shaped
///      calldata to the assertion.
contract SettlerLikeV4Real is IUnlockCallback {
    bytes4 internal constant UNISWAPV4_ACTION =
        bytes4(keccak256("UNISWAPV4(address,address,uint256,bool,uint256,uint256,bytes,uint256)"));

    IPoolManager public immutable manager;

    PoolKey internal pendingKey;
    IPoolManager.SwapParams internal pendingParams;
    bool internal pendingSet;

    constructor(IPoolManager manager_) {
        manager = manager_;
    }

    function queueSwap(PoolKey calldata key, IPoolManager.SwapParams calldata params) external {
        pendingKey = key;
        pendingParams = params;
        pendingSet = true;
    }

    function execute(MockZeroExSettlerSlippage calldata, bytes[] calldata actions, bytes32) external returns (bool) {
        for (uint256 i; i < actions.length; ++i) {
            bytes calldata action = actions[i];
            if (action.length < 4) {
                continue;
            }
            if (bytes4(action[:4]) == UNISWAPV4_ACTION) {
                require(pendingSet, "NO_PENDING_SWAP");
                pendingSet = false;
                manager.unlock("");
            }
        }
        return true;
    }

    function unlockCallback(bytes calldata) external returns (bytes memory) {
        require(msg.sender == address(manager), "ONLY_MANAGER");

        PoolKey memory key = pendingKey;
        IPoolManager.SwapParams memory params = pendingParams;

        BalanceDelta delta = manager.swap(key, params, "");

        int128 d0 = delta.amount0();
        int128 d1 = delta.amount1();

        Currency input = params.zeroForOne ? key.currency0 : key.currency1;
        Currency output = params.zeroForOne ? key.currency1 : key.currency0;
        int128 inputDelta = params.zeroForOne ? d0 : d1;
        int128 outputDelta = params.zeroForOne ? d1 : d0;

        if (inputDelta < 0) {
            uint256 owed = uint256(uint128(-inputDelta));
            manager.sync(input);
            IERC20Like(Currency.unwrap(input)).transfer(address(manager), owed);
            manager.settle();
        }
        if (outputDelta > 0) {
            manager.take(output, address(this), uint256(uint128(outputDelta)));
        }

        return "";
    }
}
