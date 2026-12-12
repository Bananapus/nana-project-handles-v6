// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {IUniversalResolver} from "@ensdomains/ens-contracts/contracts/universalResolver/IUniversalResolver.sol";

/// @notice Manages ENS handles for Juicebox projects — allows setting ENS name parts for any project and verifying
/// them against the ENS text record. A verified handle means the ENS name's "juicebox" text record matches
/// "chainId:projectId".
interface IJBProjectHandles {
    //*********************************************************************//
    // ------------------------------ events ----------------------------- //
    //*********************************************************************//

    /// @notice Emitted when ENS name parts are set for a project.
    /// @param chainId The chain ID of the network the project is on.
    /// @param projectId The ID of the project whose ENS name parts were set.
    /// @param handle The formatted ENS handle string.
    /// @param parts The parts of the ENS name that were set.
    /// @param caller The address that set the ENS name parts.
    event SetEnsNameParts(
        uint256 indexed chainId, uint256 indexed projectId, string handle, string[] parts, address caller
    );

    /// @notice Emitted when the ENS Universal Resolver is set.
    /// @param resolver The new ENS Universal Resolver.
    /// @param caller The address that set it.
    event SetEnsResolver(IUniversalResolver indexed resolver, address caller);

    //*********************************************************************//
    // ------------------------- external views -------------------------- //
    //*********************************************************************//

    /// @notice The ENS Universal Resolver used to read handle text records.
    /// @return The ENS Universal Resolver.
    function ensResolver() external view returns (IUniversalResolver);

    /// @notice The parts of the stored ENS name of a project.
    /// @param chainId The chain ID of the network on which the project ID exists.
    /// @param projectId The ID of the project to get the ENS name of.
    /// @param setter The address that set the requested record in this contract.
    /// @return The parts of the ENS name of a project.
    function ensNamePartsOf(uint256 chainId, uint256 projectId, address setter) external view returns (string[] memory);

    /// @notice Returns a project's verified handle, or the empty string if unverified.
    /// @param chainId The chain ID of the network the project is on.
    /// @param projectId The ID of the project to get the handle of.
    /// @param setter The address which set the requested handle.
    /// @return handle The project's verified handle.
    function handleOf(uint256 chainId, uint256 projectId, address setter) external view returns (string memory handle);

    /// @notice The key of the ENS text record which points back to a project.
    /// @return The text key string.
    function TEXT_KEY() external view returns (string memory);

    //*********************************************************************//
    // ----------------------- external transactions --------------------- //
    //*********************************************************************//

    /// @notice Point from a Juicebox project to an ENS node.
    /// @dev Callers must provide ENS-normalized names (lowercase, ENSIP-15). ASCII control characters, DEL, and dots
    /// are rejected. Unicode normalization (ENSIP-15) is the caller's and client's responsibility, not this contract's.
    /// @param chainId The chain ID of the network the project is on.
    /// @param projectId The ID of the project to set an ENS handle for.
    /// @param parts The parts of the ENS domain to use as the project handle, excluding the trailing .eth.
    function setEnsNamePartsFor(uint256 chainId, uint256 projectId, string[] memory parts) external;

    /// @notice Point the contract at a different ENS Universal Resolver. Owner only.
    /// @param resolver The ENS Universal Resolver to read handle text records through.
    function setEnsResolver(IUniversalResolver resolver) external;
}
