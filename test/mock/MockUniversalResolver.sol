// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {ENS} from "@ensdomains/ens-contracts/contracts/registry/ENS.sol";

/// @notice A minimal ENS Universal Resolver for unit tests. It looks the node up in the v1 registry address (which the
/// tests mock) and wraps the resolver's raw answer the way the real Universal Resolver does: `(bytes, address)`.
/// @dev The DNS-encoded name is ignored; `JBProjectHandles.t.sol` pins the exact calldata, and the fork test runs the
/// real Universal Resolver.
contract MockUniversalResolver {
    ENS internal constant _ENS_REGISTRY = ENS(0x00000000000C2E074eC69A0dFb2997BA6C7d2e1e);

    error ResolverNotFound(bytes name);
    error ResolverError(bytes errorData);

    function resolve(bytes calldata name, bytes calldata data) external view returns (bytes memory, address) {
        address resolver = _ENS_REGISTRY.resolver(bytes32(data[4:36]));
        if (resolver == address(0)) revert ResolverNotFound(name);
        (bool success, bytes memory result) = resolver.staticcall(data);
        if (!success) revert ResolverError(result);
        return (result, resolver);
    }
}

/// @notice A stateless Universal Resolver for parser harnesses: the `name` argument carries the resolver address, and
/// the resolver's raw answer comes back wrapped as `(bytes, address)`, so malformed string shapes reach the parser.
contract PassthroughUniversalResolver {
    error ResolverError(bytes errorData);

    function resolve(bytes calldata name, bytes calldata data) external view returns (bytes memory, address) {
        // forge-lint: disable-next-line(unsafe-typecast)
        address resolver = address(bytes20(name));
        (bool success, bytes memory result) = resolver.staticcall(data);
        if (!success) revert ResolverError(result);
        return (result, resolver);
    }
}

/// @notice A Universal Resolver that answers every call with fixed raw bytes, to test each parser guard on its own.
contract RawUniversalResolver {
    bytes internal _response;

    constructor(bytes memory response) {
        _response = response;
    }

    fallback(bytes calldata) external returns (bytes memory) {
        bytes memory response = _response;
        assembly {
            return(add(response, 32), mload(response))
        }
    }
}

/// @notice A Universal Resolver whose answer is a valid `"1:1"` record followed by `padWords` words of padding, so the
/// response is large but still fits inside the gas stipend and reaches the parser.
contract PaddedUniversalResolver {
    uint256 internal immutable _PAD_WORDS;

    constructor(uint256 padWords) {
        _PAD_WORDS = padWords;
    }

    fallback() external {
        uint256 size = 192 + _PAD_WORDS * 32;
        assembly {
            let ptr := mload(0x40)
            mstore(ptr, 64)
            mstore(add(ptr, 32), 0)
            mstore(add(ptr, 64), sub(size, 96))
            mstore(add(ptr, 96), 32)
            mstore(add(ptr, 128), 3)
            mstore(add(ptr, 160), "1:1")
            return(ptr, size)
        }
    }
}
