// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {ITextResolver} from "@ensdomains/ens-contracts/contracts/resolvers/profiles/ITextResolver.sol";
import {IUniversalResolver} from "@ensdomains/ens-contracts/contracts/universalResolver/IUniversalResolver.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {ERC2771Context} from "@openzeppelin/contracts/metatx/ERC2771Context.sol";
import {Context} from "@openzeppelin/contracts/utils/Context.sol";
import {Strings} from "@openzeppelin/contracts/utils/Strings.sol";

import {IJBProjectHandles} from "./interfaces/IJBProjectHandles.sol";

/// @notice Allows anyone to associate a Juicebox project with an ENS name, creating a human-readable handle.
/// Verification is bidirectional: the caller sets ENS name parts here, and the ENS name must have a text record
/// (key: "juicebox") containing "chainId:projectId" pointing back. If both directions match, clients treat the ENS
/// name as the project's verified handle.
/// @dev Text records are read through an ENS Universal Resolver, which handles ENSv1, ENSv2 and ENSIP-10 wildcard
/// names in one call. The owner can point the contract at a new Universal Resolver when ENS ships one.
/// @dev Name parts are stored in reverse order — ["jbx", "dao", "foo"] represents foo.dao.jbx.eth. Input is
/// validated against ASCII control characters, DEL, and dots. Unicode normalization (ENSIP-15) and any Unicode
/// formatting-character filtering are the caller's and client's responsibility, not this contract's.
contract JBProjectHandles is IJBProjectHandles, ERC2771Context, Ownable {
    //*********************************************************************//
    // --------------------------- custom errors ------------------------- //
    //*********************************************************************//

    /// @notice Thrown when one of the ENS name parts is empty.
    /// @param parts The full set of name parts that was provided.
    error JBProjectHandles_EmptyNamePart(string[] parts);

    /// @notice Thrown when "eth" is used as a name part, which would create an ambiguous handle.
    /// @param parts The full set of name parts that was provided.
    error JBProjectHandles_EthPartNotAllowed(string[] parts);

    /// @notice Thrown when an ENS name part contains unsupported characters.
    /// @param part The invalid name part.
    error JBProjectHandles_InvalidNamePart(string part);

    /// @notice Thrown when no ENS name parts are provided for a project handle.
    /// @param chainId The chain ID the handle was being set for.
    /// @param projectId The project ID the handle was being set for.
    /// @param caller The account that attempted to set the handle.
    error JBProjectHandles_NoParts(uint256 chainId, uint256 projectId, address caller);

    //*********************************************************************//
    // ------------------------- public constants ------------------------ //
    //*********************************************************************//

    /// @notice The key of the ENS text record which points back to a project.
    string public constant override TEXT_KEY = "juicebox";

    //*********************************************************************//
    // ----------------------- internal constants ------------------------ //
    //*********************************************************************//

    /// @notice The hash of the reserved "eth" ENS name part.
    bytes32 internal constant _ETH_NAME_PART_HASH = keccak256("eth");

    /// @notice Maximum ENS text-record bytes copied from a resolver response.
    /// @dev Verified records are `chainId:projectId`, so this leaves room for very large decimal IDs while bounding
    /// name-owner-controlled resolver gas griefing.
    uint256 internal constant _MAX_TEXT_RECORD_LENGTH = 256;

    /// @notice Gas stipend forwarded to the Universal Resolver when reading a handle text record.
    /// @dev A mainnet Universal Resolver `text` read costs roughly 110k gas, including the name-owner-controlled
    /// resolver it reaches. The stipend leaves headroom while preventing a hostile resolver from burning the whole
    /// read's gas budget. Combined with the bounded return-data copy, a hostile resolver can only ever soft-fail the
    /// lookup to `""`.
    uint256 internal constant _RESOLVER_GAS_LIMIT = 300_000;

    //*********************************************************************//
    // --------------------- public stored properties -------------------- //
    //*********************************************************************//

    /// @notice The ENS Universal Resolver used to read handle text records.
    /// @dev The zero address (or any address without code) makes every handle read as unverified.
    IUniversalResolver public override ensResolver;

    //*********************************************************************//
    // --------------------- private stored properties ------------------- //
    //*********************************************************************//

    /// @notice ENS name parts set by different addresses for different projects.
    /// @dev The `ensParts` ["jbx", "dao", "foo"] represents foo.dao.jbx.eth.
    /// @custom:param chainId The chain ID of the network the project is on.
    /// @custom:param projectId The ID of the project to get the ENS parts of.
    /// @custom:param setter The address that set the requested `ensParts`.
    mapping(uint256 chainId => mapping(uint256 projectId => mapping(address setter => string[] ensParts))) private
        _ensNamePartsOf;

    //*********************************************************************//
    // ---------------------------- constructor -------------------------- //
    //*********************************************************************//

    /// @param trustedForwarder The trusted forwarder for the ERC2771Context.
    /// @param owner The address that can update the ENS Universal Resolver.
    /// @param resolver The ENS Universal Resolver to read handle text records through.
    constructor(
        address trustedForwarder,
        address owner,
        IUniversalResolver resolver
    )
        ERC2771Context(trustedForwarder)
        Ownable(owner)
    {
        ensResolver = resolver;
        emit SetEnsResolver({resolver: resolver, caller: _msgSender()});
    }

    //*********************************************************************//
    // ----------------------- external transactions --------------------- //
    //*********************************************************************//

    /// @notice Point the contract at a different ENS Universal Resolver, for when ENS deploys a new one.
    /// @dev Only the owner can call this.
    /// @param resolver The ENS Universal Resolver to read handle text records through.
    function setEnsResolver(IUniversalResolver resolver) external override onlyOwner {
        ensResolver = resolver;
        emit SetEnsResolver({resolver: resolver, caller: _msgSender()});
    }

    /// @notice Point from a Juicebox project to an ENS node.
    /// @dev The `parts` ["jbx", "dao", "foo"] represents foo.dao.jbx.eth.
    /// @dev Callers must provide ENS-normalized names (lowercase, ENSIP-15). ASCII control characters, DEL, and dots
    /// are rejected here; higher-byte Unicode (invisible codepoints like U+2060, the Tags block, etc.) is NOT
    /// filtered onchain because an onchain denylist cannot be complete and a partial one is a false safety signal.
    /// Clients must apply ENSIP-15 normalization off-chain before trusting a returned handle.
    /// @param chainId The chain ID of the network the project is on.
    /// @param projectId The ID of the project to set an ENS handle for.
    /// @param parts The parts of the ENS domain to use as the project handle, excluding the trailing .eth.
    function setEnsNamePartsFor(uint256 chainId, uint256 projectId, string[] memory parts) external override {
        // Cache the number of ENS name parts.
        uint256 partsLength = parts.length;

        // Make sure there are ENS name parts.
        if (partsLength == 0) {
            revert JBProjectHandles_NoParts({chainId: chainId, projectId: projectId, caller: _msgSender()});
        }

        // Make sure no provided parts are empty or contain unsafe ASCII bytes.
        for (uint256 i; i < partsLength; i++) {
            string memory part = parts[i];
            bytes memory partBytes = bytes(part);

            if (partBytes.length == 0) {
                revert JBProjectHandles_EmptyNamePart({parts: parts});
            }

            // Reject "eth" as a name part to prevent ambiguous handles (e.g. "foo.eth.eth").
            if (keccak256(partBytes) == _ETH_NAME_PART_HASH) {
                revert JBProjectHandles_EthPartNotAllowed({parts: parts});
            }

            // Reject ASCII control characters (< 0x20), DEL (0x7F), and dots. Higher-byte Unicode handling is
            // delegated to off-chain ENSIP-15 normalization — see contract NatSpec.
            for (uint256 j; j < partBytes.length; j++) {
                bytes1 b = partBytes[j];
                if (b < 0x20 || b == 0x7f || b == ".") {
                    revert JBProjectHandles_InvalidNamePart({part: part});
                }
            }
        }

        // Store the parts.
        _ensNamePartsOf[chainId][projectId][_msgSender()] = parts;

        emit SetEnsNameParts({
            chainId: chainId, projectId: projectId, handle: _formatHandle(parts), parts: parts, caller: _msgSender()
        });
    }

    //*********************************************************************//
    // ------------------------- external views -------------------------- //
    //*********************************************************************//

    /// @notice The parts of the stored ENS name of a project.
    /// @param chainId The chain ID of the network on which the project ID exists.
    /// @param projectId The ID of the project to get the ENS name of.
    /// @param setter The address that set the requested record in this contract.
    /// @return The parts of the ENS name of a project.
    function ensNamePartsOf(
        uint256 chainId,
        uint256 projectId,
        address setter
    )
        external
        view
        override
        returns (string[] memory)
    {
        return _ensNamePartsOf[chainId][projectId][setter];
    }

    /// @notice Returns a project's verified handle, or the empty string if unverified.
    /// @dev Verified means the ENS text record with `TEXT_KEY` contains `chainId:projectId`.
    /// @param chainId The chain ID of the network the project is on.
    /// @param projectId The ID of the project to get the handle of.
    /// @param setter The address which set the requested handle.
    /// @return handle The project's verified handle.
    function handleOf(
        uint256 chainId,
        uint256 projectId,
        address setter
    )
        external
        view
        override
        returns (string memory)
    {
        // Get a reference to the project's ENS name parts.
        string[] memory ensNameParts = _ensNamePartsOf[chainId][projectId][setter];

        // Return an empty string if not found.
        if (ensNameParts.length == 0) return "";

        // If the Universal Resolver has no code (unset, or a chain without ENS), return empty instead of reverting.
        address resolver = address(ensResolver);
        if (resolver.code.length == 0) return "";

        // DNS-encode the name. A label longer than 255 bytes cannot be an ENS name.
        bytes memory dnsName = _dnsEncode(ensNameParts);
        if (dnsName.length == 0) return "";

        // Find the text record that the ENS name is mapped to. The answer comes from a name-owner-controlled resolver,
        // so use a low-level call to soft-fail malformed return data the same way as a reverting resolver.
        string memory textRecord =
            _textRecordOf({resolver: resolver, dnsName: dnsName, hashedName: _namehash(ensNameParts)});

        // Return empty string if text record from ENS name doesn't match `projectId` and `chainId`.
        if (
            keccak256(bytes(textRecord))
                != keccak256(bytes(string.concat(Strings.toString(chainId), ":", Strings.toString(projectId))))
        ) return "";

        // Format the handle from the name parts.
        return _formatHandle(ensNameParts);
    }

    //*********************************************************************//
    // -------------------------- internal views ------------------------- //
    //*********************************************************************//

    /// @notice DNS-encodes ENS name parts with the trailing "eth", as the Universal Resolver expects.
    /// @param ensNameParts The ENS name parts to encode, in reverse order.
    /// @return dnsName The DNS-encoded name, or empty if a label is longer than 255 bytes.
    function _dnsEncode(string[] memory ensNameParts) internal pure returns (bytes memory dnsName) {
        for (uint256 i = ensNameParts.length; i > 0; i--) {
            bytes memory label = bytes(ensNameParts[i - 1]);
            if (label.length > 255) return "";
            dnsName = abi.encodePacked(dnsName, uint8(label.length), label);
        }
        dnsName = abi.encodePacked(dnsName, uint8(3), "eth", uint8(0));
    }

    /// @notice Formats ENS name parts into a handle.
    /// @param ensNameParts The ENS name parts to format into a handle.
    /// @return handle The formatted ENS handle.
    function _formatHandle(string[] memory ensNameParts) internal pure returns (string memory handle) {
        // Cache the number of ENS name parts.
        uint256 partsLength = ensNameParts.length;

        // Concatenate each name part.
        for (uint256 i = 1; i <= partsLength; i++) {
            // Compute the handle.
            handle = string(abi.encodePacked(handle, ensNameParts[partsLength - i]));

            // Add a dot if this part isn't the last.
            if (i < partsLength) handle = string(abi.encodePacked(handle, "."));
        }
    }

    /// @notice The calldata prefix length added by the trusted forwarder.
    /// @return The context suffix length.
    function _contextSuffixLength() internal view override(Context, ERC2771Context) returns (uint256) {
        return ERC2771Context._contextSuffixLength();
    }

    /// @notice Returns the calldata, preferred to use over `msg.data`.
    /// @return The `msg.data` of this call.
    function _msgData() internal view override(Context, ERC2771Context) returns (bytes calldata) {
        return ERC2771Context._msgData();
    }

    /// @notice Returns the sender, preferred to use over `msg.sender`.
    /// @return sender The sender address of this call.
    function _msgSender() internal view override(Context, ERC2771Context) returns (address sender) {
        return ERC2771Context._msgSender();
    }

    /// @notice Returns a namehash for an ENS name.
    /// @dev See https://eips.ethereum.org/EIPS/eip-137.
    /// @param ensNameParts The parts of an ENS name to hash.
    /// @return namehash The namehash for the ENS name parts.
    function _namehash(string[] memory ensNameParts) internal pure returns (bytes32 namehash) {
        // Hash the trailing "eth" suffix.
        namehash = keccak256(abi.encodePacked(namehash, keccak256(abi.encodePacked("eth"))));

        // Build the visible handle for hashing.
        bytes memory handle = bytes(_formatHandle(ensNameParts));

        // Get a reference to the current label's end. Labels are hashed from right to left.
        uint256 labelEnd = handle.length;

        // Hash each dot-separated label.
        for (uint256 i = handle.length; i > 0; i--) {
            if (handle[i - 1] != ".") continue;

            namehash =
                keccak256(abi.encodePacked(namehash, keccak256(_slice({input: handle, start: i, end: labelEnd}))));
            labelEnd = i - 1;
        }

        // Hash the leftmost label.
        namehash = keccak256(abi.encodePacked(namehash, keccak256(_slice({input: handle, start: 0, end: labelEnd}))));
    }

    /// @notice Returns the sub-slice `input[start:end]`.
    /// @param input The byte string to slice.
    /// @param start The inclusive start index of the slice.
    /// @param end The exclusive end index of the slice.
    /// @return output The bytes from `start` (inclusive) to `end` (exclusive).
    function _slice(bytes memory input, uint256 start, uint256 end) internal pure returns (bytes memory output) {
        output = new bytes(end - start);

        for (uint256 i; i < output.length; i++) {
            output[i] = input[start + i];
        }
    }

    /// @notice Reads the handle text record through the Universal Resolver, returning an empty string on failure.
    /// @param resolver The ENS Universal Resolver to query.
    /// @param dnsName The DNS-encoded ENS name.
    /// @param hashedName The ENS namehash of the same name.
    /// @return textRecord The text record, or empty if the call or ABI return data is invalid.
    function _textRecordOf(
        address resolver,
        bytes memory dnsName,
        bytes32 hashedName
    )
        internal
        view
        returns (string memory textRecord)
    {
        // The answer comes from a name-owner-controlled resolver, so use a low-level call instead of a typed
        // `try/catch`. A typed return would still ABI-decode a successful-but-malformed response in this frame.
        bytes memory callData = abi.encodeCall(
            IUniversalResolver.resolve, (dnsName, abi.encodeCall(ITextResolver.text, (hashedName, TEXT_KEY)))
        );

        // A `(bytes, address)` return wrapping one `string` is laid out as: bytes offset, resolver address, bytes
        // length, string offset, string length, string data. Copy at most those five words plus
        // `_MAX_TEXT_RECORD_LENGTH` string bytes. Copying an arbitrarily large response before applying the cap would
        // let the resolver drive this read's gas (memory expansion grows with return-data size).
        uint256 length;
        bool valid;
        bytes memory result;

        // Forward only a bounded gas stipend. `gas()` is forwarded only when it is already below the stipend (EIP-150
        // would clamp it anyway), so a well-behaved resolver never sees less gas than it otherwise would.
        uint256 stipend = gasleft();
        if (stipend > _RESOLVER_GAS_LIMIT) stipend = _RESOLVER_GAS_LIMIT;

        assembly {
            // staticcall with a zero output region so the EVM does not auto-copy the full response into memory.
            let success := staticcall(stipend, resolver, add(callData, 32), mload(callData), 0, 0)

            // The total size actually returned, even though only the capped prefix is copied below.
            let returnSize := returndatasize()

            // Allocate a scratch buffer and copy at most five words plus the capped string bytes into it.
            result := mload(0x40)
            let copySize := returnSize
            if gt(copySize, add(160, _MAX_TEXT_RECORD_LENGTH)) { copySize := add(160, _MAX_TEXT_RECORD_LENGTH) }
            mstore(0x40, add(result, add(copySize, 32)))
            mstore(result, copySize)
            returndatacopy(add(result, 32), 0, copySize)

            // A standard return has the bytes at offset 64 and the wrapped string at offset 32. Cap the length, and
            // require the bytes and the response to actually hold the string they claim so a truncated response
            // soft-fails too. The cap prevents a name-owner-controlled resolver from returning a huge, valid ABI string
            // that readers must copy before the later `chainId:projectId` equality check rejects it.
            if and(success, iszero(lt(copySize, 160))) {
                length := mload(add(result, 160))
                valid := and(
                    and(eq(mload(add(result, 32)), 64), eq(mload(add(result, 128)), 32)),
                    and(
                        iszero(gt(length, _MAX_TEXT_RECORD_LENGTH)),
                        and(
                            iszero(lt(mload(add(result, 96)), add(64, length))),
                            iszero(lt(returnSize, add(160, length)))
                        )
                    )
                )
            }
        }

        if (!valid) return "";

        bytes memory textBytes = bytes(textRecord = new string(length));
        for (uint256 i; i < length;) {
            // Copy the string bytes by hand from the bounded buffer; malformed resolver data soft-fails above.
            textBytes[i] = result[160 + i];
            unchecked {
                ++i;
            }
        }
    }
}
