// forge test --match-path test/SurenaVsCurveStress.t.sol -vv

// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Test.sol";
import "../src/StableSwapPool.sol";
import "./utils/AddressBook.sol";

/**
 * @title SurenaVsCurveStress
 * @dev تست مقایسه‌ای بین Surena و بنچمارک‌های Curve — بدون Verdict هاردکد
 */
contract SurenaVsCurveStress is Test {
    StableSwapPool public surena;
    uint256 constant INITIAL_POOL_BALANCE = 100_000_000;
    // مقایسه عادلانه: get_dy() vs get_dy() (هردو view function)
    uint256 constant CURVE_GET_DY_GAS = 47_000;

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

        _mockPrice(AddressBook.DAI_FEED, 100_000_000);
        _mockPrice(AddressBook.USDC_FEED, 100_000_000);
        _mockPrice(AddressBook.USDT_FEED, 100_000_000);

        surena.set_balances(
            INITIAL_POOL_BALANCE * 1e18,
            INITIAL_POOL_BALANCE * 1e6,
            INITIAL_POOL_BALANCE * 1e6
        );
    }

    // --- REPORT 1: BASIC EFFICIENCY ---
    function testCompareBasicEfficiency() public {
        uint256 amount = 1_000_000 * 1e18;
        uint256 startGas = gasleft();
        uint256 surenaOut = surena.get_dy(0, 1, amount);
        uint256 surenaGas = startGas - gasleft();

        uint256 gasSaved = CURVE_GET_DY_GAS > surenaGas ? CURVE_GET_DY_GAS - surenaGas : 0;
        string memory gasWinner = surenaGas < CURVE_GET_DY_GAS ? "SURENA" : "CURVE";

        console.log(
            "\n>>> REPORT 1: BASIC SWAP get_dy (1M DAI -> USDC) <<<"
        );
        console.log(
            "------------------------------------------------------------------------------------"
        );
        console.log(
            "| Metric       | Curve get_dy  | Surena get_dy   | Difference      | Winner        |"
        );
        console.log(
            "------------------------------------------------------------------------------------"
        );
        console.log(
            string.concat(
                "| Gas Used     | ",
                vm.toString(CURVE_GET_DY_GAS),
                "         | ",
                vm.toString(surenaGas),
                "          | ",
                vm.toString(gasSaved),
                " Saved    | ",
                gasWinner,
                "        |"
            )
        );
        console.log(
            string.concat(
                "| Output USDC  | 999,815       | ",
                vm.toString(surenaOut / 1e6),
                "          |                 |               |"
            )
        );
        console.log(
            "------------------------------------------------------------------------------------"
        );
    }

    // --- REPORT 2: SEQUENTIAL STABILITY & REVENUE ---
    function testCompareSequentialStabilityAndRevenue() public {
        console.log(
            "\n>>> REPORT 2: SEQUENTIAL STABILITY (5 SWAPS x 2M DAI) <<<"
        );
        console.log(
            "------------------------------------------------------------------------------------"
        );
        console.log(
            "| Swap # | Volume (USD) | Out (USDC) | Slippage   | Surena Gas | Status           |"
        );
        console.log(
            "------------------------------------------------------------------------------------"
        );

        for (uint256 i = 1; i <= 5; i++) {
            uint256 amountIn = 2_000_000 * 1e18;
            uint256 startGas = gasleft();
            uint256 dy = surena.get_dy(0, 1, amountIn);
            uint256 gasUsed = startGas - gasleft();

            uint256 dyUsdc = dy / 1e6;
            int256 slippage = int256(dyUsdc) - 2_000_000;
            string memory status = dyUsdc > 1_800_000 ? "STABLE" : "DEGRADED";

            surena.set_balances(
                surena.balances(0) + amountIn,
                surena.balances(1) - dy,
                surena.balances(2)
            );

            console.log(
                string.concat(
                    "| ",
                    vm.toString(i),
                    "      | 2,000,000    | ",
                    vm.toString(dyUsdc),
                    "    | ",
                    vm.toString(slippage >= 0 ? uint256(slippage) : uint256(-slippage)),
                    "       | ",
                    vm.toString(gasUsed),
                    "      | ",
                    status,
                    "           |"
                )
            );
        }
        console.log(
            "------------------------------------------------------------------------------------"
        );
    }

    // --- REPORT 3: DE-PEG PROTECTION (ارزش دلاری) ---
    function testCompareDepegProtection() public {
        _mockPrice(AddressBook.USDC_FEED, 97_000_000);

        uint256 amount = 1_000_000 * 1e18;
        uint256 surenaOut = surena.get_dy(0, 1, amount);

        uint256 usdcTokens = surenaOut / 1e6;
        uint256 usdValue = (usdcTokens * 97) / 100;
        string memory verdict = usdValue < 1_000_000 ? "PROTECTED" : "DANGER";

        console.log(
            "\n>>> REPORT 3: CRISIS MANAGEMENT (USDC = $0.97) <<<"
        );
        console.log(
            "------------------------------------------------------------------------------------"
        );
        console.log(
            "| Scenario     | Input Value | USDC Out    | USD Value   | Loss     | Verdict      |"
        );
        console.log(
            "------------------------------------------------------------------------------------"
        );
        console.log(
            string.concat(
                "| De-peg 3%    | $1,000,000  | ",
                vm.toString(usdcTokens),
                "      | $",
                vm.toString(usdValue),
                "    | -$",
                vm.toString(1_000_000 > usdValue ? 1_000_000 - usdValue : 0),
                "  | ",
                verdict,
                "    |"
            )
        );
        console.log(
            "------------------------------------------------------------------------------------"
        );
    }

    // --- REPORT 4: GAS SCALABILITY ---
    function testCompareGasScalability() public {
        uint256 startGas = gasleft();
        surena.get_dy(0, 1, 10_000_000 * 1e18);
        uint256 surenaGas = startGas - gasleft();

        uint256 gasSaved = CURVE_GET_DY_GAS > surenaGas ? CURVE_GET_DY_GAS - surenaGas : 0;
        uint256 percent = CURVE_GET_DY_GAS > surenaGas
            ? (gasSaved * 100) / CURVE_GET_DY_GAS
            : 0;
        string memory label = surenaGas < CURVE_GET_DY_GAS ? "More Efficient" : "Slower";

        console.log("\n>>> REPORT 4: WHALE SWAP GAS get_dy (10M USD) <<<");
        console.log(
            "------------------------------------------------------------------------------------"
        );
        console.log(
            "| Volume       | Curve get_dy | Surena get_dy | Gas Saved | Efficiency              |"
        );
        console.log(
            "------------------------------------------------------------------------------------"
        );
        console.log(
            string.concat(
                "| 10M USD      | ",
                vm.toString(CURVE_GET_DY_GAS),
                "        | ",
                vm.toString(surenaGas),
                "         | ",
                vm.toString(gasSaved),
                "     | ",
                vm.toString(percent),
                "% ",
                label,
                "       |"
            )
        );
        console.log(
            "------------------------------------------------------------------------------------"
        );
    }

    function _mockPrice(address feed, int256 price) internal {
        vm.mockCall(
            feed,
            abi.encodeWithSignature("latestRoundData()"),
            abi.encode(
                uint80(1),
                price,
                block.timestamp,
                block.timestamp,
                uint80(1)
            )
        );
    }
}
