// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";

import {CredibleTest} from "../../../src/CredibleTest.sol";
import {ZeroExSettlerAssertion} from "../../../src/protection/swaps/examples/ZeroExSettlerAssertion.sol";
import {
    ZeroExSettlerMainnetSwapIntrospectionAssertion
} from "../../../src/protection/swaps/examples/ZeroExSettlerMainnetSwapIntrospectionAssertion.sol";

import {ERC20Mock} from "../../fixtures/swaps/ERC20Mock.sol";
import {MockZeroExSettler, MockZeroExSettlerSlippage} from "../../fixtures/swaps/MockZeroExSettler.sol";
import {MockZeroExSettlerRegistry} from "../../fixtures/swaps/MockZeroExSettlerRegistry.sol";
import {MockUniV2Pair} from "../../fixtures/swaps/MockUniV2Pair.sol";
import {MockUniV3Pool} from "../../fixtures/swaps/MockUniV3Pool.sol";
import {MockUniV4PoolManager} from "../../fixtures/swaps/MockUniV4PoolManager.sol";

/// @title ZeroExSettlerAssertionTest
/// @notice cl.assertion-armed regression tests for 0x Settler router assertions.
/// @dev Covers registry freshness, recipient minimum-credit, and pre-approved transfer-source
///      checks against small Settler-shaped mocks.
contract ZeroExSettlerAssertionTest is Test, CredibleTest {
    uint128 internal constant TAKER_SUBMITTED_FEATURE = 2;
    uint160 internal constant Q96 = 2 ** 96;
    address internal constant UNI_V3_FACTORY = 0x1F98431c8aD98523631AE4a59f267346ea31F984;
    bytes32 internal constant UNI_V3_INIT_HASH = 0xe34f199b19b2b4f47f68442619d555527d244f78a3297ea89325f843f87b8b54;
    address internal constant MAINNET_UNI_V4_POOL_MANAGER = 0x000000000004444c5dc75cB358380D2e3dE08A90;
    bytes32 internal constant UNI_V4_POOLS_SLOT = bytes32(uint256(6));

    bytes4 internal constant UNISWAPV2_ACTION =
        bytes4(keccak256("UNISWAPV2(address,address,uint256,address,uint24,uint256)"));
    bytes4 internal constant UNISWAPV3_ACTION = bytes4(keccak256("UNISWAPV3(address,uint256,bytes,uint256)"));
    bytes4 internal constant UNISWAPV4_ACTION =
        bytes4(keccak256("UNISWAPV4(address,address,uint256,bool,uint256,uint256,bytes,uint256)"));
    bytes4 internal constant BASIC_ACTION = bytes4(keccak256("BASIC(address,uint256,address,uint256,bytes)"));

    ERC20Mock internal token;
    ERC20Mock internal sellToken;
    MockZeroExSettler internal settler;
    MockZeroExSettlerRegistry internal registry;
    MockUniV2Pair internal uniV2Pair;
    address internal recipient = makeAddr("recipient");
    address internal source = makeAddr("source");

    function setUp() public {
        token = new ERC20Mock();
        sellToken = new ERC20Mock();
        settler = new MockZeroExSettler();
        registry = new MockZeroExSettlerRegistry();
        uniV2Pair = new MockUniV2Pair(address(sellToken), address(token));
        registry.setOwnerOf(TAKER_SUBMITTED_FEATURE, address(settler));
        token.mint(address(settler), 1_000 ether);
        sellToken.mint(address(settler), 1_000 ether);
        sellToken.mint(address(uniV2Pair), 10_000 ether);
        token.mint(address(uniV2Pair), 10_000 ether);
        uniV2Pair.setReserves(10_000 ether, 10_000 ether);
    }

    function _arm(bytes4 fnSelector) internal {
        bytes memory createData = abi.encodePacked(
            type(ZeroExSettlerAssertion).creationCode,
            abi.encode(address(settler), address(registry), TAKER_SUBMITTED_FEATURE)
        );
        cl.assertion(address(settler), createData, fnSelector);
    }

    function _armSwapIntrospection(uint256 maxPriceImpactBps) internal {
        bytes memory createData = abi.encodePacked(
            type(ZeroExSettlerMainnetSwapIntrospectionAssertion).creationCode,
            abi.encode(address(settler), address(registry), TAKER_SUBMITTED_FEATURE, maxPriceImpactBps)
        );
        cl.assertion(
            address(settler),
            createData,
            ZeroExSettlerMainnetSwapIntrospectionAssertion.assertMainnetSwapLegsWithinPriceImpact.selector
        );
    }

    function _slippage(uint256 minAmountOut) internal view returns (MockZeroExSettlerSlippage memory) {
        return MockZeroExSettlerSlippage({
            recipient: payable(recipient), buyToken: address(token), minAmountOut: minAmountOut
        });
    }

    function _emptySlippage() internal view returns (MockZeroExSettlerSlippage memory) {
        return MockZeroExSettlerSlippage({recipient: payable(recipient), buyToken: address(0), minAmountOut: 0});
    }

    function _singleAction(bytes memory action) internal pure returns (bytes[] memory actions) {
        actions = new bytes[](1);
        actions[0] = action;
    }

    function _uniV2Action(address pool) internal view returns (bytes memory) {
        return abi.encodeWithSelector(
            UNISWAPV2_ACTION, address(settler), address(sellToken), uint256(10_000), pool, uint24(1), uint256(0)
        );
    }

    function _uniV3Action(address inputToken, address outputToken, uint24 poolId) internal view returns (bytes memory) {
        bytes memory path = abi.encodePacked(inputToken, uint8(0), poolId, uint160(0), outputToken);
        return abi.encodeWithSelector(UNISWAPV3_ACTION, address(settler), uint256(10_000), path, uint256(0));
    }

    function _uniV4Action(MockUniV4PoolManager.PoolKey memory key, MockUniV4PoolManager.SwapParams memory params)
        internal
        view
        returns (bytes memory)
    {
        params;
        bytes memory fills = abi.encodePacked(
            uint16(10_000),
            uint160(0),
            uint8(1),
            key.token1,
            key.fee,
            uint24(uint32(int32(key.tickSpacing))),
            key.hooks,
            uint24(0)
        );
        return abi.encodeWithSelector(
            UNISWAPV4_ACTION,
            address(settler),
            address(sellToken),
            uint256(10_000),
            false,
            uint256(0),
            uint256(1),
            fills,
            uint256(0)
        );
    }

    function _deriveUniV3Pool(address token0, address token1, uint24 poolId) internal pure returns (address) {
        bytes32 salt =
            poolId == 0 ? keccak256(abi.encode(token0, token1)) : keccak256(abi.encode(token0, token1, poolId));
        return address(uint160(uint256(keccak256(abi.encodePacked(hex"ff", UNI_V3_FACTORY, salt, UNI_V3_INIT_HASH)))));
    }

    function _etchUniV3Pool(address pool, uint256 amountOut) internal {
        MockUniV3Pool implementation = new MockUniV3Pool();
        vm.etch(pool, address(implementation).code);
        MockUniV3Pool(pool).setSwapState(Q96, address(token), amountOut);
        token.mint(pool, 1_000 ether);
    }

    function _etchUniV4PoolManager(bytes32 slot0Slot, uint256 amountOut) internal {
        MockUniV4PoolManager implementation = new MockUniV4PoolManager();
        vm.etch(MAINNET_UNI_V4_POOL_MANAGER, address(implementation).code);
        MockUniV4PoolManager(MAINNET_UNI_V4_POOL_MANAGER).setExtsload(slot0Slot, bytes32(uint256(Q96)));
        MockUniV4PoolManager(MAINNET_UNI_V4_POOL_MANAGER).setOutput(address(token), amountOut);
        token.mint(MAINNET_UNI_V4_POOL_MANAGER, 1_000 ether);
    }

    function _uniV4Slot0Slot(MockUniV4PoolManager.PoolKey memory key) internal pure returns (bytes32) {
        bytes32 poolId = keccak256(abi.encode(key.token0, key.token1, key.fee, key.tickSpacing, key.hooks));
        return keccak256(abi.encode(poolId, UNI_V4_POOLS_SLOT));
    }

    /// @notice Current registry Settler passes the liveness/freshness assertion.
    function testCurrentRegistrySettlerPasses() public {
        settler.setTransferAmount(100 ether);

        _arm(ZeroExSettlerAssertion.assertSettlerRegistered.selector);
        settler.execute(_slippage(100 ether), new bytes[](0), bytes32(0));
    }

    /// @notice Previous registry Settler passes to support 0x API dwell-time routing.
    function testPreviousRegistrySettlerPasses() public {
        registry.setOwnerOf(TAKER_SUBMITTED_FEATURE, makeAddr("newSettler"));
        registry.setPrev(TAKER_SUBMITTED_FEATURE, address(settler));
        settler.setTransferAmount(100 ether);

        _arm(ZeroExSettlerAssertion.assertSettlerRegistered.selector);
        settler.execute(_slippage(100 ether), new bytes[](0), bytes32(0));
    }

    /// @notice An unregistered Settler trips the registry freshness assertion.
    function testUnregisteredSettlerTrips() public {
        registry.setOwnerOf(TAKER_SUBMITTED_FEATURE, makeAddr("newSettler"));
        registry.setPrev(TAKER_SUBMITTED_FEATURE, makeAddr("oldSettler"));
        settler.setTransferAmount(100 ether);

        _arm(ZeroExSettlerAssertion.assertSettlerRegistered.selector);
        vm.expectRevert(bytes("0xSettler: unregistered settler"));
        settler.execute(_slippage(100 ether), new bytes[](0), bytes32(0));
    }

    /// @notice Recipient balance delta at least equal to signed minimum passes.
    function testRecipientMinimumCreditPasses() public {
        settler.setTransferAmount(100 ether);

        _arm(ZeroExSettlerAssertion.assertRecipientReceivesMinimumBuyAmount.selector);
        settler.execute(_slippage(100 ether), new bytes[](0), bytes32(0));
    }

    /// @notice A successful call that credits less than `minAmountOut` trips the assertion.
    function testRecipientMinimumCreditTrips() public {
        settler.setTransferAmount(99 ether);

        _arm(ZeroExSettlerAssertion.assertRecipientReceivesMinimumBuyAmount.selector);
        vm.expectRevert(bytes("0xSettler: recipient credited below minimum"));
        settler.execute(_slippage(100 ether), new bytes[](0), bytes32(0));
    }

    /// @notice Settler-funded transfers pass when the transfer source has no pre-call approval.
    function testNoPreApprovedTransferSourcePasses() public {
        settler.setTransferAmount(100 ether);

        _arm(ZeroExSettlerAssertion.assertNoPreApprovedTransferSource.selector);
        settler.execute(_slippage(100 ether), new bytes[](0), bytes32(0));
    }

    /// @notice Transfers from an account that pre-approved the Settler trip the allowance assertion.
    function testPreApprovedTransferSourceTrips() public {
        token.mint(source, 100 ether);
        vm.prank(source);
        token.approve(address(settler), 100 ether);
        settler.setTransferSource(source);
        settler.setTransferAmount(100 ether);

        _arm(ZeroExSettlerAssertion.assertNoPreApprovedTransferSource.selector);
        vm.expectRevert(bytes("0xSettler: transfer source pre-approved settler"));
        settler.execute(_slippage(100 ether), new bytes[](0), bytes32(0));
    }

    /// @notice Constructor rejects nonsensical price-impact thresholds.
    function testMainnetSwapIntrospectionRejectsInvalidThreshold() public {
        vm.expectRevert(bytes("0xSettler: invalid price impact bps"));
        new ZeroExSettlerMainnetSwapIntrospectionAssertion(
            address(settler), address(registry), TAKER_SUBMITTED_FEATURE, 10_000
        );
    }

    /// @notice Supported Uni V2 legs pass when execution clears the configured floor.
    function testMainnetUniV2PriceImpactPasses() public {
        settler.setSwapAmounts(100 ether, 98 ether);

        _armSwapIntrospection(9_000);
        settler.execute(_emptySlippage(), _singleAction(_uniV2Action(address(uniV2Pair))), bytes32(0));
    }

    /// @notice Supported Uni V2 legs trip when output is below the configured floor.
    function testMainnetUniV2PriceImpactTrips() public {
        settler.setSwapAmounts(100 ether, 5 ether);

        _armSwapIntrospection(9_000);
        vm.expectRevert(bytes("0xSettler: intermediate price impact too high"));
        settler.execute(_emptySlippage(), _singleAction(_uniV2Action(address(uniV2Pair))), bytes32(0));
    }

    /// @notice Supported Uni V3 mainnet-fork legs pass when execution clears the configured floor.
    function testMainnetUniV3PriceImpactPasses() public {
        uint24 poolId = 500;
        address pool = _deriveUniV3Pool(address(sellToken), address(token), poolId);
        _etchUniV3Pool(pool, 98 ether);
        settler.setSwapAmounts(100 ether, 98 ether);

        _armSwapIntrospection(9_000);
        settler.execute(
            _emptySlippage(), _singleAction(_uniV3Action(address(sellToken), address(token), poolId)), bytes32(0)
        );
    }

    /// @notice Supported Uni V3 mainnet-fork legs trip when output is below the configured floor.
    function testMainnetUniV3PriceImpactTrips() public {
        uint24 poolId = 500;
        address pool = _deriveUniV3Pool(address(sellToken), address(token), poolId);
        _etchUniV3Pool(pool, 5 ether);
        settler.setSwapAmounts(100 ether, 5 ether);

        _armSwapIntrospection(9_000);
        vm.expectRevert(bytes("0xSettler: intermediate price impact too high"));
        settler.execute(
            _emptySlippage(), _singleAction(_uniV3Action(address(sellToken), address(token), poolId)), bytes32(0)
        );
    }

    /// @notice Supported Uni V4 PoolManager swap calls pass when execution clears the configured floor.
    function testMainnetUniV4PriceImpactPasses() public {
        MockUniV4PoolManager.PoolKey memory key = MockUniV4PoolManager.PoolKey({
            token0: address(sellToken), token1: address(token), fee: 3000, tickSpacing: 60, hooks: address(0)
        });
        MockUniV4PoolManager.SwapParams memory params = MockUniV4PoolManager.SwapParams({
            zeroForOne: true, amountSpecified: -int256(100 ether), sqrtPriceLimitX96: 0
        });
        _etchUniV4PoolManager(_uniV4Slot0Slot(key), 98 ether);
        settler.setSwapAmounts(100 ether, 98 ether);

        _armSwapIntrospection(9_000);
        settler.execute(_emptySlippage(), _singleAction(_uniV4Action(key, params)), bytes32(0));
    }

    /// @notice Supported Uni V4 PoolManager swap calls trip when output is below the configured floor.
    function testMainnetUniV4PriceImpactTrips() public {
        MockUniV4PoolManager.PoolKey memory key = MockUniV4PoolManager.PoolKey({
            token0: address(sellToken), token1: address(token), fee: 3000, tickSpacing: 60, hooks: address(0)
        });
        MockUniV4PoolManager.SwapParams memory params = MockUniV4PoolManager.SwapParams({
            zeroForOne: true, amountSpecified: -int256(100 ether), sqrtPriceLimitX96: 0
        });
        _etchUniV4PoolManager(_uniV4Slot0Slot(key), 5 ether);
        settler.setSwapAmounts(100 ether, 5 ether);

        _armSwapIntrospection(9_000);
        vm.expectRevert(bytes("0xSettler: intermediate price impact too high"));
        settler.execute(_emptySlippage(), _singleAction(_uniV4Action(key, params)), bytes32(0));
    }

    /// @notice Known but unsupported mainnet action models are explicitly skipped in v1.
    function testMainnetUnsupportedActionSkips() public {
        bytes memory basicAction =
            abi.encodeWithSelector(BASIC_ACTION, address(sellToken), uint256(10_000), makeAddr("pool"), uint256(0), "");

        _armSwapIntrospection(9_000);
        settler.execute(_emptySlippage(), _singleAction(basicAction), bytes32(0));
    }
}
