// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

/**
 * @title BaseAddressBook
 * @dev آدرس‌های رسمی توکن‌ها و اوراکل‌های چِین‌لینک در شبکه Base Mainnet
 */
library BaseAddressBook {
    // --- Tokens ---
    address public constant USDC = 0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913;
    address public constant DAI = 0x50c5725949A6F0c72E6C4a641F24049A917DB0Cb;
    address public constant USDT = 0xfde4C96c8593536E31F229EA8f37b2ADa2699bb2;

    // --- Chainlink Price Feeds (Base Mainnet) ---
    // منبع: https://docs.chain.link/data-feeds/price-feeds/addresses?network=base
    address public constant USDC_FEED =
        0x7e860098F58bBFC8648a4311b374B1D669a2bc6B;
    address public constant DAI_FEED =
        0x471B91930783311550478158a910A58466666666;
    address public constant USDT_FEED =
        0xECe365B379E1dD183B20fc5f022230C044d51404;
}
