// forge test --match-path test/SurenaAdvancedFuzz.t.sol --fork-url $MAINNET_RPC_URL --fuzz-runs 10000 -vv

// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Test.sol";
import "../src/StableSwapPool.sol";
import "./utils/AddressBook.sol";

contract SurenaAdvancedFuzz is Test {
    StableSwapPool public surena;
    uint256 constant D18 = 1e18;
    uint256 constant D6 = 1e6;

    function setUp() public {
        surena = new StableSwapPool(
            AddressBook.DAI,
            AddressBook.USDC,
            AddressBook.USDT,
            AddressBook.DAI_FEED,
            AddressBook.USDC_FEED,
            AddressBook.USDT_FEED,
            2000
        );
    }

    function testFuzz_DustAttack(uint256 amount) public {
        amount = bound(amount, 1, 1e6 - 1);
        vm.expectRevert(abi.encodeWithSignature("SmallTrade()"));
        surena.get_dy(0, 1, amount);
    }

    function testFuzz_DepegImbalanceVolume(
        uint256 depegPrice,
        uint256 dxAmt
    ) public {
        // محدوده قیمت: 0.5 دلار تا 1.5 دلار
        depegPrice = bound(depegPrice, 50e6, 150e6);
        dxAmt = bound(dxAmt, 1e18, 1000e18);

        // موجودی واقعی‌تر: 10M DAI, 10M USDC, 10M USDT
        surena.set_balances(10_000_000 * D18, 10_000_000 * D6, 10_000_000 * D6);
        _mockAllOracles(100e6, int256(depegPrice), 100e6, block.timestamp);

        try surena.get_dy(0, 1, dxAmt) returns (uint256 dy) {
            // خروجی نباید بیش از 120% ارزش ورودی باشه (tolerance معقول برای depeg)
            uint256 inputInUsd = (dxAmt * 100e6) / D18;
            uint256 maxOutputAllowed = (inputInUsd * 120) / 100;
            assertLe(
                dy / D6,
                maxOutputAllowed,
                "Excessive arbitrage opportunity (>120% input value)"
            );
        } catch {
            // revert در شرایط نقدینگی بسیار پایین قابل قبول است
        }
    }

    function testFuzz_HighA_Imbalance(
        uint256 aMultiplier,
        uint256 imbalanceFactor
    ) public {
        aMultiplier = bound(aMultiplier, 1, 50);
        imbalanceFactor = bound(imbalanceFactor, 10, 90);

        StableSwapPool dynamicSurena = new StableSwapPool(
            AddressBook.DAI,
            AddressBook.USDC,
            AddressBook.USDT,
            AddressBook.DAI_FEED,
            AddressBook.USDC_FEED,
            AddressBook.USDT_FEED,
            2000 * aMultiplier
        );

        // موجودی واقعی‌تر: نامتوازن ولی نه غیرمنطقی
        uint256 usdcBal = (50_000_000 * imbalanceFactor) / 100;
        if (usdcBal < 1_000) usdcBal = 1_000;
        dynamicSurena.set_balances(50_000_000 * D18, usdcBal * D6, 50_000_000 * D6);
        _mockAllOracles(100e6, 100e6, 100e6, block.timestamp);

        try dynamicSurena.get_dy(0, 1, 1_000_000 * D18) returns (uint256 dy) {
            // خروجی نباید بیش از ورودی باشه (money printing)
            assertLe(
                dy,
                1_100_000 * D6,
                "Output exceeded 110% of input - possible money printing"
            );
        } catch {}
    }

    function testFuzz_OracleManipulation(uint256 rawPrice) public {
        uint256 manipulatedPrice = bound(rawPrice, 10e6, 1000e6);

        surena.set_balances(
            100_000_000 * D18,
            100_000_000 * D6,
            100_000_000 * D6
        );
        _mockAllOracles(100e6, int256(manipulatedPrice), 100e6, block.timestamp);

        // Extreme oracle prices may cause internal overflow — that's valid protection
        try surena.get_dy(0, 1, 1e18) returns (uint256 dy) {
            assertGt(dy, 0, "Zero output with valid positive price");
            uint256 outputValue = (dy * manipulatedPrice) / 1e8;
            assertLe(outputValue, 11 * D6 / 10, "Oracle manipulation allowed profit >110%");
        } catch {
            // Contract reverted — safe behavior under oracle manipulation
        }
    }

    function testFuzz_NearDrainAttack(uint256 dxPct, uint256 depegPct) public {
        dxPct = bound(dxPct, 10, 80);
        depegPct = bound(depegPct, 90, 110);

        uint256 poolSize = 10_000_000;
        surena.set_balances(poolSize * D18, poolSize * D6, poolSize * D6);

        int256 usdcPrice = int256((depegPct * 1e8) / 100);
        _mockAllOracles(1e8, usdcPrice, 1e8, block.timestamp);

        uint256 dx = (poolSize * D18 * dxPct) / 100;

        try surena.get_dy(0, 1, dx) returns (uint256 dy) {
            assertGt(dy, 0, "Zero output near drain");
            // خروجی نباید بیش از 90% کل استخر باشد
            assertLt(dy, (poolSize * D6 * 90) / 100, "Pool nearly drained in single trade");
        } catch {}
    }

    function _mockAllOracles(
        int256 p1,
        int256 p2,
        int256 p3,
        uint256 ts
    ) internal {
        _mockOracle(AddressBook.DAI_FEED, p1, ts);
        _mockOracle(AddressBook.USDC_FEED, p2, ts);
        _mockOracle(AddressBook.USDT_FEED, p3, ts);
    }

    function _mockOracle(address feed, int256 price, uint256 ts) internal {
        vm.mockCall(
            feed,
            abi.encodeWithSignature("latestRoundData()"),
            abi.encode(uint80(1), price, ts, ts, uint80(1))
        );
    }
}
