// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {StableSwapPool} from "../src/StableSwapPool.sol";
import {AddressBook} from "./utils/AddressBook.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

interface ICurve3Pool {
    function get_dy(int128 i, int128 j, uint256 dx) external view returns (uint256);
    function balances(uint256 i) external view returns (uint256);
}

interface IV3Quoter {
    function quoteExactInputSingle(
        address tokenIn,
        address tokenOut,
        uint24 fee,
        uint256 amountIn,
        uint160 sqrtPriceLimitX96
    ) external returns (uint256 amountOut);
}

contract SurenaComparisonTest is Test {
    StableSwapPool public surena;

    ICurve3Pool internal constant CURVE = ICurve3Pool(AddressBook.CURVE_3POOL);
    IV3Quoter internal constant V3_QUOTER = IV3Quoter(0xb27308f9F90D607463bb33eA1BeBb41C27CE5AB6);

    // UniV3 DAI/USDC pool — 0.01% fee tier (optimized for stablecoins)
    address internal constant V3_DAI_USDC_POOL = 0x5777d92f208679DB4b9778590Fa3CAB3aC9e2168;

    IERC20 internal constant DAI = IERC20(AddressBook.DAI);
    IERC20 internal constant USDC = IERC20(AddressBook.USDC);

    uint256 internal constant DECIMALS = 1e6;
    uint256[3] internal VOLUMES = [uint256(100_000), 1_000_000, 10_000_000];

    function setUp() public {
        vm.createSelectFork(vm.envString("MAINNET_RPC_URL"));

        surena = new StableSwapPool(
            AddressBook.DAI,
            AddressBook.USDC,
            AddressBook.DAI_FEED,
            AddressBook.USDC_FEED,
            2000
        );

        _mockPrice(AddressBook.DAI_FEED, 100_000_000);
        _mockPrice(AddressBook.USDC_FEED, 100_000_000);
    }

    // ═══════════════════════════════════════════════════════════════════
    // Test 1: Fair comparison vs Curve — matching Curve's real reserves
    // ═══════════════════════════════════════════════════════════════════
    function testFairComparison_vs_Curve() public {
        uint256 curveDai = CURVE.balances(0);
        uint256 curveUsdc = CURVE.balances(1);

        surena.set_balances(curveDai, curveUsdc);

        emit log("===========================================================================");
        emit log("FAIR COMPARISON: SURENA vs CURVE 3Pool (Matching Reserves)");
        emit log("===========================================================================");
        emit log(
            string.concat("Curve DAI Reserve:   ", vm.toString(curveDai / 1e18), " DAI")
        );
        emit log(
            string.concat("Curve USDC Reserve:  ", vm.toString(curveUsdc / DECIMALS), " USDC")
        );
        emit log("Surena Reserves:     MATCHED to Curve");
        emit log("---------------------------------------------------------------------------");
        emit log(
            "| Volume     | Curve Out    | Surena Out   | Diff         | Winner     |"
        );
        emit log(
            "|------------|-------------|-------------|-------------|------------|"
        );

        for (uint256 i = 0; i < VOLUMES.length; i++) {
            uint256 amountIn = VOLUMES[i] * 1e18;

            uint256 curveOut = CURVE.get_dy(0, 1, amountIn);

            uint256 surenaOut = 0;
            try surena.get_dy(0, 1, amountIn) returns (uint256 out) {
                surenaOut = out;
            } catch {}

            string memory cText = vm.toString(curveOut / DECIMALS);
            string memory sText = surenaOut == 0
                ? "-"
                : vm.toString(surenaOut / DECIMALS);
            string memory diff = surenaOut == 0
                ? "-"
                : _formatDiff(surenaOut, curveOut);
            string memory winner = surenaOut == 0
                ? "N/A"
                : (surenaOut >= curveOut ? "SURENA" : "CURVE");

            emit log(
                string(
                    abi.encodePacked(
                        "| ",
                        _padRight(_volLabel(VOLUMES[i]), 10),
                        " | ",
                        _padLeft(cText, 11),
                        " | ",
                        _padLeft(sText, 11),
                        " | ",
                        _padLeft(diff, 11),
                        " | ",
                        _padRight(winner, 10),
                        " |"
                    )
                )
            );
        }
        emit log(
            "|------------|-------------|-------------|-------------|------------|"
        );
    }

    // ═══════════════════════════════════════════════════════════════════
    // Test 2: Fair comparison vs UniV3 — matching UniV3's real reserves
    // ═══════════════════════════════════════════════════════════════════
    function testFairComparison_vs_UniV3() public {
        uint256 v3Dai = DAI.balanceOf(V3_DAI_USDC_POOL);
        uint256 v3Usdc = USDC.balanceOf(V3_DAI_USDC_POOL);

        surena.set_balances(v3Dai, v3Usdc);

        emit log("===========================================================================");
        emit log("FAIR COMPARISON: SURENA vs UNISWAP V3 (Matching Reserves)");
        emit log("===========================================================================");
        emit log(
            string.concat("UniV3 DAI Reserve:   ", vm.toString(v3Dai / 1e18), " DAI")
        );
        emit log(
            string.concat("UniV3 USDC Reserve:  ", vm.toString(v3Usdc / DECIMALS), " USDC")
        );
        emit log("Surena Reserves:     MATCHED to UniV3");
        emit log(
            string.concat("UniV3 Fee Tier:      0.01%")
        );
        emit log("---------------------------------------------------------------------------");
        emit log(
            "| Volume     | UniV3 Out   | Surena Out   | Diff         | Winner     |"
        );
        emit log(
            "|------------|-------------|-------------|-------------|------------|"
        );

        for (uint256 i = 0; i < VOLUMES.length; i++) {
            uint256 amountIn = VOLUMES[i] * 1e18;

            uint256 v3Out = 0;
            try V3_QUOTER.quoteExactInputSingle(
                address(DAI),
                address(USDC),
                100,
                amountIn,
                0
            ) returns (uint256 out) {
                v3Out = out;
            } catch {}

            uint256 surenaOut = 0;
            try surena.get_dy(0, 1, amountIn) returns (uint256 out) {
                surenaOut = out;
            } catch {}

            string memory v3Text = v3Out == 0
                ? "-"
                : vm.toString(v3Out / DECIMALS);
            string memory sText = surenaOut == 0
                ? "-"
                : vm.toString(surenaOut / DECIMALS);
            string memory diff = (v3Out == 0 || surenaOut == 0)
                ? "-"
                : _formatDiff(surenaOut, v3Out);
            string memory winner = (v3Out == 0 || surenaOut == 0)
                ? "N/A"
                : (surenaOut >= v3Out ? "SURENA" : "UNI V3");

            emit log(
                string(
                    abi.encodePacked(
                        "| ",
                        _padRight(_volLabel(VOLUMES[i]), 10),
                        " | ",
                        _padLeft(v3Text, 11),
                        " | ",
                        _padLeft(sText, 11),
                        " | ",
                        _padLeft(diff, 11),
                        " | ",
                        _padRight(winner, 10),
                        " |"
                    )
                )
            );
        }
        emit log(
            "|------------|-------------|-------------|-------------|------------|"
        );
    }

    // ═══════════════════════════════════════════════════════════════════
    // Test 3: Gas comparison — get_dy() across all protocols
    // ═══════════════════════════════════════════════════════════════════
    function testGasComparison_get_dy() public {
        uint256 curveDai = CURVE.balances(0);
        uint256 curveUsdc = CURVE.balances(1);
        surena.set_balances(curveDai, curveUsdc);

        uint256 amountIn = 1_000_000 * 1e18;

        emit log("===========================================================================");
        emit log("GAS COMPARISON: get_dy() - 1M DAI -> USDC");
        emit log("===========================================================================");

        // Curve gas
        uint256 g1 = gasleft();
        CURVE.get_dy(0, 1, amountIn);
        uint256 curveGas = g1 - gasleft();

        // UniV3 gas (quoter simulates swap internally)
        uint256 v3Gas = 0;
        {
            uint256 g2 = gasleft();
            try V3_QUOTER.quoteExactInputSingle(
                address(DAI), address(USDC), 100, amountIn, 0
            ) {
                v3Gas = g2 - gasleft();
            } catch {}
        }

        // Surena gas
        uint256 g3 = gasleft();
        surena.get_dy(0, 1, amountIn);
        uint256 surenaGas = g3 - gasleft();

        emit log(
            string.concat("Curve 3Pool:    ", vm.toString(curveGas), " gas")
        );
        emit log(
            string.concat(
                "Uniswap V3:     ",
                v3Gas > 0 ? vm.toString(v3Gas) : "N/A",
                " gas"
            )
        );
        emit log(
            string.concat("Surena:         ", vm.toString(surenaGas), " gas")
        );
        emit log("---------------------------------------------------------------------------");

        if (surenaGas < curveGas) {
            uint256 pctVsCurve = ((curveGas - surenaGas) * 100) / curveGas;
            emit log(
                string.concat(
                    "Surena vs Curve:  ",
                    vm.toString(pctVsCurve),
                    "% faster"
                )
            );
        }
        if (v3Gas > 0 && surenaGas < v3Gas) {
            uint256 pctVsV3 = ((v3Gas - surenaGas) * 100) / v3Gas;
            emit log(
                string.concat(
                    "Surena vs UniV3:  ",
                    vm.toString(pctVsV3),
                    "% faster"
                )
            );
        }
    }

    // ── Helpers ──────────────────────────────────────────────────────

    function _formatDiff(
        uint256 surenaOut,
        uint256 otherOut
    ) internal pure returns (string memory) {
        if (surenaOut >= otherOut) {
            return string.concat("+", vm.toString((surenaOut - otherOut) / DECIMALS));
        } else {
            return string.concat("-", vm.toString((otherOut - surenaOut) / DECIMALS));
        }
    }

    function _volLabel(uint256 vol) internal pure returns (string memory) {
        if (vol == 100_000) return "100K DAI";
        if (vol == 1_000_000) return "1M DAI";
        if (vol == 10_000_000) return "10M DAI";
        if (vol == 100_000_000) return "100M DAI";
        return "? DAI";
    }

    function _padLeft(
        string memory str,
        uint256 len
    ) internal pure returns (string memory) {
        bytes memory b = bytes(str);
        if (b.length >= len) return str;
        bytes memory result = new bytes(len);
        uint256 offset = len - b.length;
        for (uint256 i = 0; i < offset; i++) result[i] = " ";
        for (uint256 i = 0; i < b.length; i++) result[offset + i] = b[i];
        return string(result);
    }

    function _padRight(
        string memory str,
        uint256 len
    ) internal pure returns (string memory) {
        bytes memory b = bytes(str);
        if (b.length >= len) return str;
        bytes memory result = new bytes(len);
        for (uint256 i = 0; i < b.length; i++) result[i] = b[i];
        for (uint256 i = b.length; i < len; i++) result[i] = " ";
        return string(result);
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
