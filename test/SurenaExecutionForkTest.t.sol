// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import {Test} from "forge-std/Test.sol";
import {StableSwapPool} from "../src/StableSwapPool.sol";
import {AddressBook} from "./utils/AddressBook.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

interface ICurve3Pool {
    function exchange(int128 i, int128 j, uint256 dx, uint256 min_dy) external;
}

interface IUSDTNoReturn {
    function approve(address spender, uint256 value) external;
}

contract SurenaExecutionForkTest is Test {
    ICurve3Pool internal constant CURVE_3POOL = ICurve3Pool(
        AddressBook.CURVE_3POOL
    );
    IERC20 internal constant DAI = IERC20(AddressBook.DAI);
    IUSDTNoReturn internal constant USDT = IUSDTNoReturn(AddressBook.USDT);
    IERC20 internal constant USDC = IERC20(AddressBook.USDC);

    uint256 internal constant DECIMALS = 1e6;
    uint256 internal constant POOL_DAI = 100_000_000 * 1e18;
    uint256 internal constant POOL_USDC = 100_000_000 * DECIMALS;
    uint256 internal constant POOL_USDT = 100_000_000 * DECIMALS;

    uint256[4] internal SIZES = [
        uint256(100_000 * DECIMALS),
        uint256(1_000_000 * DECIMALS),
        uint256(10_000_000 * DECIMALS),
        uint256(100_000_000 * DECIMALS)
    ];
    uint256[4] internal SIZES_18 = [
        uint256(100_000 * 1e18),
        uint256(1_000_000 * 1e18),
        uint256(10_000_000 * 1e18),
        uint256(100_000_000 * 1e18)
    ];

    address internal trader = address(0xB0B);
    StableSwapPool internal surena;

    function setUp() public {
        vm.createSelectFork(vm.envString("MAINNET_RPC_URL"));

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

        surena.set_balances(POOL_DAI, POOL_USDC, POOL_USDT);

        deal(AddressBook.DAI, address(surena), POOL_DAI);
        deal(AddressBook.USDC, address(surena), POOL_USDC);
        deal(AddressBook.USDT, address(surena), POOL_USDT);

        deal(AddressBook.USDT, trader, 150_000_000 * DECIMALS);

        vm.prank(trader);
        USDT.approve(AddressBook.CURVE_3POOL, type(uint256).max);

        vm.prank(trader);
        USDT.approve(address(surena), type(uint256).max);

        deal(AddressBook.DAI, trader, 150_000_000 * 1e18);

        vm.prank(trader);
        DAI.approve(AddressBook.CURVE_3POOL, type(uint256).max);

        vm.prank(trader);
        DAI.approve(address(surena), type(uint256).max);
    }

    function testExecutionComparison_RealSwap_USDT_to_USDC() public {
        emit log("===========================================================================");
        emit log("REAL SWAP EXECUTION (USDT -> USDC) ON MAINNET FORK");
        emit log("Curve.exchange(2,1,dx,0) vs Surena.exchange(2,1,dx,0)");
        emit log("===========================================================================");
        emit log(
            "| Size  | CurveOut | SurenaOut | Diff | CurveGas | SurenaGas | CurveStatus | SurenaStatus |"
        );
        emit log(
            "|-------|----------|-----------|------|----------|-----------|-------------|--------------|"
        );

        for (uint256 i = 0; i < SIZES.length; i++) {
            uint256 amountIn = SIZES[i];
            uint256 snap = vm.snapshotState();

            uint256 curveOut = 0;
            uint256 surenaOut = 0;
            uint256 curveGas = 0;
            uint256 surenaGas = 0;
            bool curveExec = false;
            bool surenaExec = false;

            try this.runCurve(amountIn) returns (uint256 out, uint256 gasUsed) {
                curveOut = out;
                curveGas = gasUsed;
                curveExec = true;
            } catch {}

            vm.revertToState(snap);

            try this.runSurena(amountIn) returns (uint256 out, uint256 gasUsed) {
                surenaOut = out;
                surenaGas = gasUsed;
                surenaExec = true;
            } catch {}

            vm.revertToState(snap);

            _logRow(
                amountIn,
                curveOut,
                surenaOut,
                curveGas,
                surenaGas,
                curveExec ? "EXEC" : "REVERT",
                surenaExec ? "EXEC" : "REVERT"
            );
        }

        emit log(
            "|-------|----------|-----------|------|----------|-----------|-------------|--------------|"
        );
    }

    function testExecutionComparison_RealSwap_DAI_to_USDC() public {
        emit log("===========================================================================");
        emit log("REAL SWAP EXECUTION (DAI -> USDC) ON MAINNET FORK");
        emit log("Curve.exchange(0,1,dx,0) vs Surena.exchange(0,1,dx,0)");
        emit log("===========================================================================");
        emit log(
            "| Size  | CurveOut | SurenaOut | Diff | CurveGas | SurenaGas | CurveStatus | SurenaStatus |"
        );
        emit log(
            "|-------|----------|-----------|------|----------|-----------|-------------|--------------|"
        );

        for (uint256 i = 0; i < SIZES_18.length; i++) {
            uint256 amountIn = SIZES_18[i];
            uint256 snap = vm.snapshotState();

            uint256 curveOut = 0;
            uint256 surenaOut = 0;
            uint256 curveGas = 0;
            uint256 surenaGas = 0;
            bool curveExec = false;
            bool surenaExec = false;

            try
                this.runCurveDai(amountIn)
            returns (uint256 out, uint256 gasUsed) {
                curveOut = out;
                curveGas = gasUsed;
                curveExec = true;
            } catch {}

            vm.revertToState(snap);

            try
                this.runSurenaDai(amountIn)
            returns (uint256 out, uint256 gasUsed) {
                surenaOut = out;
                surenaGas = gasUsed;
                surenaExec = true;
            } catch {}

            vm.revertToState(snap);

            _logRow(
                amountIn,
                curveOut,
                surenaOut,
                curveGas,
                surenaGas,
                curveExec ? "EXEC" : "REVERT",
                surenaExec ? "EXEC" : "REVERT"
            );
        }

        emit log(
            "|-------|----------|-----------|------|----------|-----------|-------------|--------------|"
        );
    }

    function runCurve(
        uint256 amountIn
    ) external returns (uint256 amountOut, uint256 gasUsed) {
        vm.startPrank(trader);
        uint256 beforeOut = USDC.balanceOf(trader);
        uint256 gasBefore = gasleft();
        CURVE_3POOL.exchange(2, 1, amountIn, 0);
        gasUsed = gasBefore - gasleft();
        amountOut = USDC.balanceOf(trader) - beforeOut;
        vm.stopPrank();
    }

    function runSurena(
        uint256 amountIn
    ) external returns (uint256 amountOut, uint256 gasUsed) {
        vm.startPrank(trader);
        uint256 beforeOut = USDC.balanceOf(trader);
        uint256 gasBefore = gasleft();
        surena.exchange(2, 1, amountIn, 0);
        gasUsed = gasBefore - gasleft();
        amountOut = USDC.balanceOf(trader) - beforeOut;
        vm.stopPrank();
    }

    function runCurveDai(
        uint256 amountIn
    ) external returns (uint256 amountOut, uint256 gasUsed) {
        vm.startPrank(trader);
        uint256 beforeOut = USDC.balanceOf(trader);
        uint256 gasBefore = gasleft();
        CURVE_3POOL.exchange(0, 1, amountIn, 0);
        gasUsed = gasBefore - gasleft();
        amountOut = USDC.balanceOf(trader) - beforeOut;
        vm.stopPrank();
    }

    function runSurenaDai(
        uint256 amountIn
    ) external returns (uint256 amountOut, uint256 gasUsed) {
        vm.startPrank(trader);
        uint256 beforeOut = USDC.balanceOf(trader);
        uint256 gasBefore = gasleft();
        surena.exchange(0, 1, amountIn, 0);
        gasUsed = gasBefore - gasleft();
        amountOut = USDC.balanceOf(trader) - beforeOut;
        vm.stopPrank();
    }

    function _logRow(
        uint256 amountIn,
        uint256 curveOut,
        uint256 surenaOut,
        uint256 curveGas,
        uint256 surenaGas,
        string memory curveStatus,
        string memory surenaStatus
    ) internal {
        string memory curveOutText = curveGas == 0
            ? "-"
            : vm.toString(curveOut / DECIMALS);
        string memory surenaOutText = surenaGas == 0
            ? "-"
            : vm.toString(surenaOut / DECIMALS);
        string memory diffText = (curveGas == 0 || surenaGas == 0)
            ? "-"
            : _formatSigned(
                (int256(surenaOut) - int256(curveOut)) / int256(DECIMALS)
            );
        string memory curveGasText = curveGas == 0
            ? "-"
            : vm.toString(curveGas);
        string memory surenaGasText = surenaGas == 0
            ? "-"
            : vm.toString(surenaGas);

        emit log(
            string(
                abi.encodePacked(
                    "| ",
                    _padRight(_amountLabel(amountIn), 5),
                    " | ",
                    _padLeft(curveOutText, 8),
                    " | ",
                    _padLeft(surenaOutText, 9),
                    " | ",
                    _padLeft(diffText, 4),
                    " | ",
                    _padLeft(curveGasText, 8),
                    " | ",
                    _padLeft(surenaGasText, 9),
                    " | ",
                    _padRight(curveStatus, 11),
                    " | ",
                    _padRight(surenaStatus, 12),
                    " |"
                )
            )
        );
    }

    function _amountLabel(uint256 amountIn) internal pure returns (string memory) {
        if (amountIn == 100_000 * DECIMALS) return "100K";
        if (amountIn == 1_000_000 * DECIMALS) return "1M";
        if (amountIn == 10_000_000 * DECIMALS) return "10M";
        if (amountIn == 100_000_000 * DECIMALS) return "100M";
        if (amountIn == 100_000 * 1e18) return "100K";
        if (amountIn == 1_000_000 * 1e18) return "1M";
        if (amountIn == 10_000_000 * 1e18) return "10M";
        if (amountIn == 100_000_000 * 1e18) return "100M";
        return "?";
    }

    function _formatSigned(int256 val) internal pure returns (string memory) {
        if (val > 0) return string.concat("+", vm.toString(uint256(val)));
        if (val < 0) return string.concat("-", vm.toString(uint256(-val)));
        return "0";
    }

    function _padLeft(string memory str, uint256 len) internal pure returns (string memory) {
        bytes memory strBytes = bytes(str);
        if (strBytes.length >= len) return str;

        bytes memory result = new bytes(len);
        uint256 offset = len - strBytes.length;

        for (uint256 i = 0; i < offset; i++) {
            result[i] = " ";
        }
        for (uint256 i = 0; i < strBytes.length; i++) {
            result[offset + i] = strBytes[i];
        }
        return string(result);
    }

    function _padRight(string memory str, uint256 len) internal pure returns (string memory) {
        bytes memory strBytes = bytes(str);
        if (strBytes.length >= len) return str;

        bytes memory result = new bytes(len);
        for (uint256 i = 0; i < strBytes.length; i++) {
            result[i] = strBytes[i];
        }
        for (uint256 i = strBytes.length; i < len; i++) {
            result[i] = " ";
        }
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
