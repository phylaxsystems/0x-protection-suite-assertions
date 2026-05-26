// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolManager} from "v4-core/PoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {PoolModifyLiquidityTest} from "v4-core/test/PoolModifyLiquidityTest.sol";

import {CredibleTest} from "../../../src/CredibleTest.sol";
import {ZeroExSettlerMainnetSwapIntrospectionAssertion} from
    "../../../src/protection/swaps/examples/ZeroExSettlerMainnetSwapIntrospectionAssertion.sol";

import {ERC20Mock} from "../../fixtures/swaps/ERC20Mock.sol";
import {MockZeroExSettlerRegistry} from "../../fixtures/swaps/MockZeroExSettlerRegistry.sol";
import {MockZeroExSettlerSlippage} from "../../fixtures/swaps/MockZeroExSettler.sol";
import {SettlerLikeV4Real} from "../../fixtures/swaps/SettlerLikeV4Real.sol";

/// @title ZeroExSettlerV4RealPoolTest
/// @notice End-to-end check of the V4 swap-introspection path against a real Uniswap V4 PoolManager.
/// @dev Deploys real v4-core PoolManager at the mainnet Settler-known address, initializes a pool with
///      real liquidity, then runs the introspection assertion over a Settler-shaped call that performs
///      a real PoolManager.swap via the standard unlock callback flow.
contract ZeroExSettlerV4RealPoolTest is Test, CredibleTest {
    address internal constant MAINNET_UNI_V4_POOL_MANAGER = 0x000000000004444c5dc75cB358380D2e3dE08A90;
    uint128 internal constant TAKER_SUBMITTED_FEATURE = 2;
    uint160 internal constant Q96 = 2 ** 96;
    bytes4 internal constant UNISWAPV4_ACTION =
        bytes4(keccak256("UNISWAPV4(address,address,uint256,bool,uint256,uint256,bytes,uint256)"));

    IPoolManager internal pm;
    PoolModifyLiquidityTest internal lp;
    ERC20Mock internal sellToken;
    ERC20Mock internal buyToken;
    PoolKey internal poolKey;

    MockZeroExSettlerRegistry internal registry;
    SettlerLikeV4Real internal settler;
    address internal recipient = makeAddr("recipient");

    function setUp() public {
        deployCodeTo("PoolManager.sol:PoolManager", abi.encode(address(this)), MAINNET_UNI_V4_POOL_MANAGER);
        pm = IPoolManager(MAINNET_UNI_V4_POOL_MANAGER);

        ERC20Mock a = new ERC20Mock();
        ERC20Mock b = new ERC20Mock();
        (sellToken, buyToken) = address(a) < address(b) ? (a, b) : (b, a);

        poolKey = PoolKey({
            currency0: Currency.wrap(address(sellToken)),
            currency1: Currency.wrap(address(buyToken)),
            fee: 3000,
            tickSpacing: 60,
            hooks: IHooks(address(0))
        });
        pm.initialize(poolKey, Q96);

        lp = new PoolModifyLiquidityTest(pm);
        sellToken.mint(address(this), 1_000_000 ether);
        buyToken.mint(address(this), 1_000_000 ether);
        sellToken.approve(address(lp), type(uint256).max);
        buyToken.approve(address(lp), type(uint256).max);
        lp.modifyLiquidity(
            poolKey,
            IPoolManager.ModifyLiquidityParams({
                tickLower: -6000, tickUpper: 6000, liquidityDelta: int256(1_000_000 ether), salt: 0
            }),
            ""
        );

        registry = new MockZeroExSettlerRegistry();
        settler = new SettlerLikeV4Real(pm);
        registry.setOwnerOf(TAKER_SUBMITTED_FEATURE, address(settler));

        sellToken.mint(address(settler), 200_000 ether);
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

    function _emptySlippage() internal view returns (MockZeroExSettlerSlippage memory) {
        return MockZeroExSettlerSlippage({recipient: payable(recipient), buyToken: address(0), minAmountOut: 0});
    }

    function _uniV4Action(uint160 sqrtPriceLimitX96) internal view returns (bytes memory) {
        bytes memory fills = abi.encodePacked(
            uint16(10_000),
            sqrtPriceLimitX96,
            uint8(1),
            abi.encodePacked(address(buyToken)),
            poolKey.fee,
            uint24(uint32(int32(poolKey.tickSpacing))),
            address(0),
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

    function _singleAction(bytes memory action) internal pure returns (bytes[] memory actions) {
        actions = new bytes[](1);
        actions[0] = action;
    }

    /// @notice Small swap against a deep pool sits well under a 5% price-impact threshold.
    function testV4RealPoolSmallSwapPasses() public {
        settler.queueSwap(
            poolKey,
            IPoolManager.SwapParams({
                zeroForOne: true,
                amountSpecified: -int256(0.01 ether),
                sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
            })
        );

        _armSwapIntrospection(500);
        settler.execute(_emptySlippage(), _singleAction(_uniV4Action(0)), bytes32(0));
    }

    /// @notice Same small swap trips a 10 bps threshold because the 0.3% pool fee alone exceeds it.
    function testV4RealPoolSmallSwapTripsTightThreshold() public {
        settler.queueSwap(
            poolKey,
            IPoolManager.SwapParams({
                zeroForOne: true,
                amountSpecified: -int256(0.01 ether),
                sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
            })
        );

        _armSwapIntrospection(10);
        vm.expectRevert(bytes("0xSettler: intermediate price impact too high"));
        settler.execute(_emptySlippage(), _singleAction(_uniV4Action(0)), bytes32(0));
    }

    /// @notice Large swap that meaningfully moves the pool trips a 1% threshold via real AMM slippage.
    function testV4RealPoolLargeSwapTrips() public {
        settler.queueSwap(
            poolKey,
            IPoolManager.SwapParams({
                zeroForOne: true,
                amountSpecified: -int256(50_000 ether),
                sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
            })
        );

        _armSwapIntrospection(100);
        vm.expectRevert(bytes("0xSettler: intermediate price impact too high"));
        settler.execute(_emptySlippage(), _singleAction(_uniV4Action(0)), bytes32(0));
    }
}
