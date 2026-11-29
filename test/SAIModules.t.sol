// SPDX-License-Identifier: CC0-1.0
pragma solidity ^0.8.24;

import {SAIBase, T} from "./SAIBase.t.sol";
import {SwarmRegistry} from "../assets/erc-8447/contracts/SwarmRegistry.sol";
import "../assets/erc-8447/contracts/SAIErrors.sol";
import {IEligibility} from "../assets/erc-8447/contracts/interfaces/IEligibility.sol";
import {AllowlistEligibility} from "../assets/erc-8447/contracts/modules/AllowlistEligibility.sol";
import {CompositeEligibility} from "../assets/erc-8447/contracts/modules/CompositeEligibility.sol";
import {ERC8004Eligibility} from "../assets/erc-8447/contracts/modules/ERC8004Eligibility.sol";
import {AssertionLevelEligibility} from "../assets/erc-8447/contracts/modules/AssertionLevelEligibility.sol";
import {IdentityStateEligibility} from "../assets/erc-8447/contracts/modules/IdentityStateEligibility.sol";
import {IERC8004Identity} from "../assets/erc-8447/contracts/modules/interfaces/IERC8004Identity.sol";
import {ITrustAssertionRegistry} from "../assets/erc-8447/contracts/modules/interfaces/ITrustAssertionRegistry.sol";
import {IAddressAnchoredIdentity} from "../assets/erc-8447/contracts/modules/interfaces/IAddressAnchoredIdentity.sol";

error ERC721NonexistentToken(uint256 tokenId);

/// Minimal identity registry: owner and wallet per agent id; an unset agent does not exist and
/// `ownerOf` reports it the way the ERC-8004 reference registry does.
contract IdentityMock is IERC8004Identity {
    mapping(uint256 => address) public owners;
    mapping(uint256 => address) public wallets;
    function set(uint256 id, address owner, address wallet) external { owners[id] = owner; wallets[id] = wallet; }
    function ownerOf(uint256 id) external view returns (address) {
        if (owners[id] == address(0)) revert ERC721NonexistentToken(id);
        return owners[id];
    }
    function getAgentWallet(uint256 id) external view returns (address) { return wallets[id]; }
}

/// Minimal trust-assertion registry: a level per (account, scheme).
contract AssertionsMock is ITrustAssertionRegistry {
    mapping(bytes32 => mapping(address => uint8)) public level;
    function set(bytes32 scheme, address a, uint8 l) external { level[scheme][a] = l; }
    function check(Subject calldata subject, bytes32 schemeId, uint8 minLevel, address[] calldata) external view returns (bool) {
        (uint256 chainId, address account) = abi.decode(subject.subjectData, (uint256, address));
        require(subject.subjectType == keccak256("account") && chainId == block.chainid, "subject");
        return level[schemeId][account] >= minLevel;
    }
}

contract IdentityStateMock is IAddressAnchoredIdentity {
    mapping(address => uint8) public states;
    function set(address a, uint8 s) external { states[a] = s; }
    function state(address a) external view returns (uint8) { return states[a]; }
}

/// An identity registry with the ERC-8004 behaviour the bonded declaration relies on: agents are
/// transferable, numbered from 0, and a transfer clears the agent wallet. `burn` removes an agent
/// but leaves its wallet entry behind, and `pause` makes every read fail, as a broken upgrade of an
/// upgradeable registry would.
contract AgentRegistryMock is IERC8004Identity {
    mapping(uint256 => address) private owners;
    mapping(uint256 => address) private wallets;
    uint256 public next;
    bool public paused;
    function mint(address to) external returns (uint256 id) { id = next++; owners[id] = to; wallets[id] = to; }
    function transfer(address to, uint256 id) external {
        require(owners[id] == msg.sender, "not owner");
        owners[id] = to;
        wallets[id] = address(0);
    }
    function setAgentWallet(uint256 id, address wallet) external { require(owners[id] == msg.sender, "not owner"); wallets[id] = wallet; }
    function burn(uint256 id) external { require(owners[id] == msg.sender, "not owner"); delete owners[id]; }
    function setPaused(bool v) external { paused = v; }
    function ownerOf(uint256 id) external view returns (address) {
        require(!paused, "registry paused");
        if (owners[id] == address(0)) revert ERC721NonexistentToken(id);
        return owners[id];
    }
    function getAgentWallet(uint256 id) external view returns (address) { require(!paused, "registry paused"); return wallets[id]; }
}

/// Lends an agent for the duration of one call and requires it back before the call ends: the
/// trustless rental Section 14.2 has to price.
contract FlashLender {
    AgentRegistryMock public immutable ids;
    constructor(AgentRegistryMock ids_) { ids = ids_; }
    function flashLoan(uint256 id, Borrower receiver, uint8 action, bytes32 swarmId) external {
        ids.transfer(address(receiver), id);
        receiver.onAgentLoan(id, action, swarmId);
        require(ids.ownerOf(id) == address(this), "not returned");
    }
}

/// An account that borrows the agent, acts while it holds it and hands it back; it can also hold an
/// agent of its own and act directly. Every action names the swarm it is for.
contract Borrower {
    uint8 constant DECLARE = 1;
    uint8 constant JOIN = 2;
    uint8 constant DECLARE_AND_JOIN = 3;
    uint8 constant JOIN_AND_REQUEST = 4;
    uint8 constant CHALLENGE_SELF = 5;
    uint8 constant COMPLETE = 6;
    AgentRegistryMock immutable ids;
    ERC8004Eligibility immutable mod;
    SwarmRegistry immutable reg;
    FlashLender immutable lender;
    bytes32 immutable charter;
    constructor(AgentRegistryMock ids_, ERC8004Eligibility mod_, SwarmRegistry reg_, FlashLender lender_, bytes32 charter_) {
        ids = ids_; mod = mod_; reg = reg_; lender = lender_; charter = charter_;
    }
    receive() external payable {}
    function borrowAndDeclare(uint256 id, bytes32 swarmId) external { lender.flashLoan(id, this, DECLARE, swarmId); }
    function borrowAndJoin(uint256 id, bytes32 swarmId) external { lender.flashLoan(id, this, JOIN, swarmId); }
    function borrowDeclareAndJoin(uint256 id, bytes32 swarmId) external { lender.flashLoan(id, this, DECLARE_AND_JOIN, swarmId); }
    function borrowJoinAndRequestWithdrawal(uint256 id, bytes32 swarmId) external { lender.flashLoan(id, this, JOIN_AND_REQUEST, swarmId); }
    function borrowAndChallengeSelf(uint256 id, bytes32 swarmId) external { lender.flashLoan(id, this, CHALLENGE_SELF, swarmId); }
    function borrowAndCompleteWithdrawal(uint256 id, bytes32 swarmId) external { lender.flashLoan(id, this, COMPLETE, swarmId); }
    function onAgentLoan(uint256 id, uint8 action, bytes32 swarmId) external {
        require(msg.sender == address(lender), "lender");
        _act(id, action, swarmId);
        ids.transfer(address(lender), id);
    }
    function act(uint256 id, uint8 action, bytes32 swarmId) external { _act(id, action, swarmId); }
    function giveTo(address to, uint256 id) external { ids.transfer(to, id); }
    function selfVoid(bytes32 swarmId) external { mod.voidDeclaration(swarmId, address(this)); }
    function completeWithdrawal(bytes32 swarmId) external { mod.completeWithdrawal(swarmId, payable(address(this))); }
    function _act(uint256 id, uint8 action, bytes32 swarmId) private {
        if (action == DECLARE || action == DECLARE_AND_JOIN) mod.declareAgent{value: mod.bond()}(swarmId, id);
        if (action == JOIN || action == DECLARE_AND_JOIN || action == JOIN_AND_REQUEST) reg.join(swarmId, keccak256("sai.role.worker"), charter);
        if (action == JOIN_AND_REQUEST) mod.requestWithdrawal(swarmId);
        if (action == CHALLENGE_SELF) reg.challenge(swarmId, address(this));
        if (action == COMPLETE) mod.completeWithdrawal(swarmId, payable(address(this)));
    }
}

/// An identity registry whose owner lookup or wallet lookup needs a sizeable, fixed amount of gas.
/// A void that read a starved lookup as "nobody" would take a holder's bond.
contract CostlyIdentity is IERC8004Identity {
    uint256 public immutable rounds;
    bool public immutable costlyOwner;
    mapping(uint256 => address) public owners;
    mapping(uint256 => address) public wallets;
    constructor(uint256 rounds_, bool costlyOwner_) { rounds = rounds_; costlyOwner = costlyOwner_; }
    function set(uint256 id, address owner, address wallet) external { owners[id] = owner; wallets[id] = wallet; }
    function _burn() private view {
        bytes32 x;
        for (uint256 i = 0; i < rounds; i++) x = keccak256(abi.encode(x, i));
        require(x != bytes32(0), "unreachable");
    }
    function ownerOf(uint256 id) external view returns (address) {
        if (costlyOwner) _burn();
        if (owners[id] == address(0)) revert ERC721NonexistentToken(id);
        return owners[id];
    }
    function getAgentWallet(uint256 id) external view returns (address) {
        if (!costlyOwner) _burn();
        return wallets[id];
    }
}

/// A registry front that catches its own costly lookup and answers `address(0)` when it fails: a
/// read that succeeds while starved.
contract CostlyLookup {
    uint256 public immutable rounds;
    mapping(uint256 => address) public owners;
    constructor(uint256 rounds_) { rounds = rounds_; }
    function set(uint256 id, address who) external { owners[id] = who; }
    function owner(uint256 id) external view returns (address) {
        bytes32 x;
        for (uint256 i = 0; i < rounds; i++) x = keccak256(abi.encode(x, i));
        require(x != bytes32(0), "unreachable");
        return owners[id];
    }
}

contract CatchingIdentity is IERC8004Identity {
    CostlyLookup public immutable lookup;
    constructor(CostlyLookup lookup_) { lookup = lookup_; }
    function ownerOf(uint256 id) external view returns (address) {
        try lookup.owner(id) returns (address a) { return a; } catch { return address(0); }
    }
    function getAgentWallet(uint256) external pure returns (address) { return address(0); }
}

/// A module that cannot tell yet for the accounts marked pending (Section 6.4), and answers from
/// an allowlist otherwise.
contract PendingModule {
    mapping(address => bool) public pending;
    mapping(address => bool) public allowed;
    function set(address a, bool pending_, bool allowed_) external { pending[a] = pending_; allowed[a] = allowed_; }
    function isEligible(bytes32, bytes32, address a) external view returns (bool) {
        if (pending[a]) revert("evidence pending");
        return allowed[a];
    }
}

contract SAIModulesTest is SAIBase {
    uint256 constant BOND = 0.01 ether;
    uint256 constant TIP = 0.001 ether;
    uint64 constant MATURITY = 1 hours;
    bytes32 constant SID = keccak256("a swarm");
    bytes32 constant SID2 = keccak256("another swarm");

    function specWithWorkerModule(address module) internal view returns (T.SwarmSpec memory spec) {
        spec = defaultSpec();
        spec.roles[1].eligibility = module;
    }

    /// An open phase whose worker role joins on its own: the account completes its admission in its
    /// own transaction, which is where a borrowed agent would be used.
    function openSpecWithWorkerModule(address module) internal view returns (T.SwarmSpec memory spec) {
        spec = specWithWorkerModule(module);
        spec.phases[0].boundary = T.Boundary.OPEN;
        spec.roles[1].selfJoin = true;
    }

    function newModule(IERC8004Identity ids) internal returns (ERC8004Eligibility) {
        return new ERC8004Eligibility(ids, BOND, TIP, MATURITY);
    }

    function declare(ERC8004Eligibility mod, address account, bytes32 swarmId, uint256 agentId) internal {
        vm.deal(account, account.balance + BOND);
        vm.prank(account);
        mod.declareAgent{value: BOND}(swarmId, agentId);
    }

    function requestAndComplete(ERC8004Eligibility mod, address account, bytes32 swarmId, address payable to) internal {
        vm.prank(account);
        mod.requestWithdrawal(swarmId);
        vm.warp(block.timestamp + MATURITY);
        vm.prank(account);
        mod.completeWithdrawal(swarmId, to);
    }

    function declared(ERC8004Eligibility mod, bytes32 swarmId, address account) internal view returns (bool d) {
        (d,,,) = mod.declarationOf(swarmId, account);
    }

    function agentOf(ERC8004Eligibility mod, bytes32 swarmId, address account) internal view returns (uint256 agentId) {
        (, agentId,,) = mod.declarationOf(swarmId, account);
    }

    function test_erc8004Eligibility() public {
        IdentityMock ids = new IdentityMock();
        ERC8004Eligibility mod = newModule(ids);
        ids.set(7, stranger, w1); // w1 is the agent wallet of agent 7
        bytes32 id = formWith(specWithWorkerModule(address(mod)), defaultObjective());
        vm.deal(w2, BOND);
        vm.prank(w2);
        vm.expectRevert("ERC8004Eligibility: not the agent's owner or wallet");
        mod.declareAgent{value: BOND}(id, 7);
        declare(mod, w1, id, 7);
        assertFalse(mod.isEligible(id, ROLE_WORKER, w1), "a declaration counts only once it has matured");
        vm.warp(block.timestamp + MATURITY);
        assertTrue(mod.isEligible(id, ROLE_WORKER, w1));
        assertFalse(mod.isEligible(id, ROLE_WORKER, w2));
        assertFalse(mod.isEligible(SID2, ROLE_WORKER, w1), "a declaration counts for its own swarm only");
        // in the swarm
        admitAndAccept(id, coord, ROLE_COORD);
        admitAndAccept(id, w1, ROLE_WORKER);
        reg.activate(id);
        // the wallet moves to another account: the live predicate fails and a challenge suspends
        ids.set(7, stranger, w3);
        (bool ev, bool ok) = reg.challenge(id, w1);
        assertTrue(ev); assertFalse(ok);
        assertEq(uint8(status(id, w1)), uint8(T.MemberStatus.SUSPENDED));
        // the agent comes back to w1 before anyone voided: reinstatement passes again
        ids.set(7, w1, address(0));
        vm.prank(coord);
        reg.reinstate(id, w1);
        assertEq(uint8(status(id, w1)), uint8(T.MemberStatus.ACTIVE));
    }

    /// v0.3: agent 0 is an agent like any other. ERC-8004 registries number from 0 (the reference
    /// registry's `_lastId++`; Agent #0 exists on the official Sepolia deployment), and v0.2 read
    /// `agentId == 0` as "no declaration", so the first agent of a registry could never be declared
    /// or hold a seat. The declaration is a flag now; `declarationOf` exposes it.
    function test_erc8004Eligibility_agentZero() public {
        IdentityMock ids = new IdentityMock();
        ERC8004Eligibility mod = newModule(ids);
        ids.set(0, w1, address(0)); // the registry's first agent, owned by w1
        bytes32 id = formWith(specWithWorkerModule(address(mod)), defaultObjective());
        assertFalse(declared(mod, id, w1));
        assertFalse(mod.isEligible(id, ROLE_WORKER, w1), "no declaration yet");
        vm.deal(w2, BOND);
        vm.prank(w2);
        vm.expectRevert("ERC8004Eligibility: not the agent's owner or wallet");
        mod.declareAgent{value: BOND}(id, 0);
        declare(mod, w1, id, 0);
        assertTrue(declared(mod, id, w1));
        assertEq(agentOf(mod, id, w1), 0);
        assertEq(mod.declarantOf(id, 0), w1);
        vm.warp(block.timestamp + MATURITY);
        assertTrue(mod.isEligible(id, ROLE_WORKER, w1), "agent 0 holds its seat");
        // a seat in the swarm, and the live predicate still binds it: the agent moves, the member is suspended
        admitAndAccept(id, coord, ROLE_COORD);
        admitAndAccept(id, w1, ROLE_WORKER);
        reg.activate(id);
        ids.set(0, stranger, address(0));
        (bool ev, bool ok) = reg.challenge(id, w1);
        assertTrue(ev); assertFalse(ok);
        assertEq(uint8(status(id, w1)), uint8(T.MemberStatus.SUSPENDED));
        // an account that declared nothing is told apart from one that declared agent 0
        assertEq(agentOf(mod, id, w3), 0);
        assertFalse(declared(mod, id, w3));
        assertFalse(mod.isEligible(id, ROLE_WORKER, w3));
        // the whole uint256 range is an id: whatever the registry issued is declarable
        ids.set(type(uint256).max, w3, address(0));
        declare(mod, w3, id, type(uint256).max);
        assertTrue(declared(mod, id, w3));
        assertEq(agentOf(mod, id, w3), type(uint256).max);
        vm.warp(block.timestamp + MATURITY);
        assertTrue(mod.isEligible(id, ROLE_WORKER, w3));
    }

    /// Revision 2.3, the holder's path: a declaration takes the bond, never counts in its own block
    /// nor before its maturity, and cannot be voided while the account holds the agent. The bond
    /// comes back in two steps: the request ends the declaration's standing at once, and the bond is
    /// returned a maturity later, to an address of the account's choosing.
    function test_erc8004Eligibility_maturityAndTwoStepWithdrawal() public {
        AgentRegistryMock ids = new AgentRegistryMock();
        ERC8004Eligibility mod = newModule(ids);
        uint256 agent = ids.mint(w1);
        bytes32 id = formWith(openSpecWithWorkerModule(address(mod)), defaultObjective());
        admitAndAccept(id, coord, ROLE_COORD);
        vm.deal(w1, 1 ether);
        vm.prank(w1);
        vm.expectRevert("ERC8004Eligibility: wrong bond");
        mod.declareAgent{value: BOND - 1}(id, agent);
        vm.prank(w1);
        vm.expectRevert("ERC8004Eligibility: zero swarm");
        mod.declareAgent{value: BOND}(bytes32(0), agent);
        declare(mod, w1, id, agent);
        vm.prank(w1);
        vm.expectRevert("ERC8004Eligibility: declaration standing");
        mod.declareAgent{value: BOND}(id, agent);
        // not in the block of the declaration, and not before the maturity has run
        vm.prank(w1);
        vm.expectRevert(SAI_Ineligible.selector);
        reg.join(id, ROLE_WORKER, CHARTER1);
        vm.warp(block.timestamp + MATURITY - 1);
        vm.prank(w1);
        vm.expectRevert(SAI_Ineligible.selector);
        reg.join(id, ROLE_WORKER, CHARTER1);
        vm.warp(block.timestamp + 1);
        vm.prank(w1);
        reg.join(id, ROLE_WORKER, CHARTER1);
        assertEq(uint8(status(id, w1)), uint8(T.MemberStatus.ACTIVE));
        // a holder cannot be voided
        vm.prank(stranger);
        vm.expectRevert("ERC8004Eligibility: still held");
        mod.voidDeclaration(id, w1);
        // the request ends the standing at once, and anyone's challenge records it
        vm.prank(w1);
        mod.requestWithdrawal(id);
        assertFalse(mod.isEligible(id, ROLE_WORKER, w1));
        (bool ev, bool ok) = reg.challenge(id, w1);
        assertTrue(ev); assertFalse(ok);
        assertEq(uint8(status(id, w1)), uint8(T.MemberStatus.SUSPENDED));
        vm.prank(w1);
        vm.expectRevert("ERC8004Eligibility: withdrawal requested");
        mod.requestWithdrawal(id);
        // the bond comes back a maturity later, to the address the account names
        vm.prank(w1);
        vm.expectRevert("ERC8004Eligibility: withdrawal not yet due");
        mod.completeWithdrawal(id, payable(judge));
        vm.warp(block.timestamp + MATURITY);
        vm.prank(w1);
        mod.completeWithdrawal(id, payable(judge));
        assertEq(judge.balance, BOND);
        assertEq(address(mod).balance, 0);
        assertFalse(declared(mod, id, w1));
        assertEq(mod.declarantOf(id, agent), address(0));
    }

    /// Revision 2.3, the lapse: whoever voids a declaration whose predicate has failed is paid the
    /// tip and the module keeps the rest, so the declarer loses the bond less the tip even when it
    /// voids its own declaration — after a sale, after its operator wallet was moved, or when the
    /// agent leaves it while a withdrawal is pending.
    function test_erc8004Eligibility_lapseForfeitsTheBond() public {
        AgentRegistryMock ids = new AgentRegistryMock();
        ERC8004Eligibility mod = newModule(ids);
        // sold with the declaration standing: no withdrawal, and a stranger's void forfeits the bond
        uint256 a = ids.mint(w2);
        declare(mod, w2, SID, a);
        vm.prank(w2);
        ids.transfer(w3, a);
        vm.prank(w2);
        vm.expectRevert("ERC8004Eligibility: not held");
        mod.requestWithdrawal(SID);
        vm.prank(stranger);
        mod.voidDeclaration(SID, w2);
        assertEq(stranger.balance, TIP);
        assertEq(mod.forfeited(), BOND - TIP);
        assertFalse(declared(mod, SID, w2));
        vm.prank(stranger);
        vm.expectRevert("ERC8004Eligibility: no declaration");
        mod.voidDeclaration(SID, w2);
        // the new owner may now declare the agent itself
        declare(mod, w3, SID, a);
        // voiding one's own lapsed declaration recovers the tip, not the bond
        uint256 b = ids.mint(w1);
        declare(mod, w1, SID, b);
        vm.prank(w1);
        ids.transfer(coord, b);
        uint256 before = w1.balance;
        vm.prank(w1);
        mod.voidDeclaration(SID, w1);
        assertEq(w1.balance, before + TIP);
        assertEq(mod.forfeited(), 2 * (BOND - TIP));
        // an operator declared through the agent wallet stands on the owner's designation
        uint256 c = ids.mint(coord);
        vm.prank(coord);
        ids.setAgentWallet(c, initiator);
        declare(mod, initiator, SID, c);
        vm.warp(block.timestamp + MATURITY);
        assertTrue(mod.isEligible(SID, ROLE_WORKER, initiator));
        vm.prank(coord);
        ids.setAgentWallet(c, coord);
        assertFalse(mod.isEligible(SID, ROLE_WORKER, initiator));
        vm.prank(judge);
        mod.voidDeclaration(SID, initiator);
        assertEq(judge.balance, TIP);
        // a withdrawal is no shelter: the agent leaves while it is pending, the bond is still forfeit
        vm.prank(w3);
        mod.requestWithdrawal(SID);
        vm.prank(w3);
        ids.transfer(stranger, a);
        vm.warp(block.timestamp + MATURITY);
        vm.prank(w3);
        vm.expectRevert("ERC8004Eligibility: not held");
        mod.completeWithdrawal(SID, payable(w3));
        vm.prank(judge);
        mod.voidDeclaration(SID, w3);
        assertEq(judge.balance, 2 * TIP);
        assertEq(mod.forfeited(), 4 * (BOND - TIP));
        assertEq(address(mod).balance, mod.forfeited(), "only what was forfeited is left");
    }

    /// Revision 2.3: one standing declaration per agent in a swarm, so an agent's owner and its wallet
    /// cannot both be eligible on it at once in that swarm; the second account waits until the first
    /// declaration has ended there (seats outlive declarations, so this is not one seat per agent).
    /// Revision 2.4: in another swarm the agent may back the other account.
    function test_erc8004Eligibility_oneAgentOneDeclaration() public {
        AgentRegistryMock ids = new AgentRegistryMock();
        ERC8004Eligibility mod = newModule(ids);
        uint256 agent = ids.mint(w1);
        vm.prank(w1);
        ids.setAgentWallet(agent, w2); // w1 owns the agent, w2 is its wallet
        declare(mod, w1, SID, agent);
        vm.deal(w2, BOND);
        vm.prank(w2);
        vm.expectRevert("ERC8004Eligibility: agent declared by another account");
        mod.declareAgent{value: BOND}(SID, agent);
        declare(mod, w2, SID2, agent); // another swarm, another bond
        assertEq(mod.declarantOf(SID2, agent), w2);
        requestAndComplete(mod, w1, SID, payable(w1));
        declare(mod, w2, SID, agent);
        assertEq(mod.declarantOf(SID, agent), w2);
        assertEq(address(mod).balance, 2 * BOND);
    }

    /// Revision 2.4, Zealynx's point (Magicians post 17): a declaration backs a seat in its own swarm
    /// and nowhere else, so one bond backs one seat however many swarms share the module instance. A
    /// holder needs a declaration, a bond and a maturity per swarm; a borrower whose declaration
    /// matured unwatched gets one seat for its bond, and its next loan finds nothing in the other swarm.
    function test_erc8004Eligibility_declarationServesOneSwarm() public {
        AgentRegistryMock ids = new AgentRegistryMock();
        ERC8004Eligibility mod = newModule(ids);
        bytes32 id1 = formWith(openSpecWithWorkerModule(address(mod)), defaultObjective());
        bytes32 id2 = formWith(openSpecWithWorkerModule(address(mod)), defaultObjective());
        // a holder: one declaration per swarm
        uint256 own = ids.mint(w1);
        declare(mod, w1, id1, own);
        vm.warp(block.timestamp + MATURITY);
        vm.prank(w1);
        reg.join(id1, ROLE_WORKER, CHARTER1);
        assertEq(uint8(status(id1, w1)), uint8(T.MemberStatus.ACTIVE));
        vm.prank(w1);
        vm.expectRevert(SAI_Ineligible.selector);
        reg.join(id2, ROLE_WORKER, CHARTER1);
        declare(mod, w1, id2, own);
        vm.prank(w1);
        vm.expectRevert(SAI_Ineligible.selector);
        reg.join(id2, ROLE_WORKER, CHARTER1);
        vm.warp(block.timestamp + MATURITY);
        vm.prank(w1);
        reg.join(id2, ROLE_WORKER, CHARTER1);
        assertEq(uint8(status(id2, w1)), uint8(T.MemberStatus.ACTIVE));
        assertEq(address(mod).balance, 2 * BOND, "two seats, two bonds");
        // a borrower: one matured declaration, one seat
        FlashLender lender = new FlashLender(ids);
        uint256 lent = ids.mint(address(lender));
        Borrower b = new Borrower(ids, mod, reg, lender, CHARTER1);
        vm.deal(address(b), 1 ether);
        b.borrowAndDeclare(lent, id1);
        vm.warp(block.timestamp + MATURITY); // nobody looked
        b.borrowAndJoin(lent, id1);
        assertEq(uint8(status(id1, address(b))), uint8(T.MemberStatus.ACTIVE));
        vm.expectRevert(SAI_Ineligible.selector);
        b.borrowAndJoin(lent, id2);
        (T.MemberStatus s2,) = reg.memberStatus(id2, address(b));
        assertEq(uint8(s2), uint8(T.MemberStatus.NONE));
    }

    /// Revision 2.4: the registry checks the initiator role once, while it forms the swarm, and the
    /// check opens no seat, so a declaration for that check would be read once, with no seat for a
    /// later challenge to suspend. The module does not serve the role: it answers
    /// `false` for it even to a holder whose declaration, made in advance for the identifier the
    /// registry assigns next, has matured, and a spec binding the module to the initiator role cannot
    /// be formed.
    function test_erc8004Eligibility_initiatorRoleIsNotServed() public {
        AgentRegistryMock ids = new AgentRegistryMock();
        ERC8004Eligibility mod = newModule(ids);
        uint256 agent = ids.mint(initiator);
        bytes32 next = keccak256(abi.encode(block.chainid, address(reg), uint256(1)));
        declare(mod, initiator, next, agent);
        vm.warp(block.timestamp + MATURITY);
        assertTrue(mod.isEligible(next, ROLE_WORKER, initiator), "the declaration has matured");
        assertFalse(mod.isEligible(next, ROLE_INITIATOR, initiator));
        T.SwarmSpec memory spec = defaultSpec();
        spec.roles = new T.RoleSpec[](3);
        spec.roles[0] = role(ROLE_COORD, 1, 1, address(0), false);
        spec.roles[1] = role(ROLE_WORKER, 1, 0, address(0), false);
        spec.roles[2] = role(ROLE_INITIATOR, 0, 0, address(mod), false);
        vm.expectRevert(SAI_Ineligible.selector);
        vm.prank(initiator);
        reg.form(spec, CHARTER1, COMMIT1, "ipfs://charter-v1", bytes32(0), origin(), defaultObjective());
        // the identifier was the right one: the next swarm formed receives it
        assertEq(formWith(defaultSpec(), defaultObjective()), next);
    }

    /// Revision 2.3, Zealynx's case (Magicians post 15): a reputable agent lent for one transaction.
    /// Borrowed once to declare and join in the same transaction, the join is refused; borrowed to
    /// declare and again, after the maturity, to join, the declaration does not survive the time in
    /// between, because the predicate fails the moment the loan ends and anyone may void it.
    function test_erc8004Eligibility_agentBorrowedTwiceForfeitsTheBond() public {
        AgentRegistryMock ids = new AgentRegistryMock();
        ERC8004Eligibility mod = newModule(ids);
        FlashLender lender = new FlashLender(ids);
        uint256 agent = ids.mint(address(lender));
        Borrower b = new Borrower(ids, mod, reg, lender, CHARTER1);
        vm.deal(address(b), 1 ether);
        bytes32 id = formWith(openSpecWithWorkerModule(address(mod)), defaultObjective());
        admitAndAccept(id, coord, ROLE_COORD);
        // one loan, one transaction: declare, join, return — the join is refused
        vm.expectRevert(SAI_Ineligible.selector);
        b.borrowDeclareAndJoin(agent, id);
        // a loan to declare; the agent is back with the lender when the transaction ends
        b.borrowAndDeclare(agent, id);
        assertTrue(declared(mod, id, address(b)));
        assertEq(ids.ownerOf(agent), address(lender));
        // the predicate has failed while the declaration stands: anyone may void it
        vm.prank(stranger);
        mod.voidDeclaration(id, address(b));
        assertEq(stranger.balance, TIP);
        assertEq(mod.forfeited(), BOND - TIP);
        // after the maturity, a second loan to join finds nothing standing
        vm.warp(block.timestamp + MATURITY);
        vm.expectRevert(SAI_Ineligible.selector);
        b.borrowAndJoin(agent, id);
        (T.MemberStatus s,) = reg.memberStatus(id, address(b));
        assertEq(uint8(s), uint8(T.MemberStatus.NONE));
    }

    /// Revision 2.3: what the bond buys is a watch, not certainty. A borrower that never holds the
    /// agent needs three loans — to declare, to join and ask for the bond back, and to complete the
    /// withdrawal — and between them the declaration stands with its predicate failed. If nobody
    /// looks in those windows it gets a seat and its whole bond back; if anyone looks, the looker is
    /// paid the tip and the bond is forfeit. Either way the seat outlives the declaration until
    /// someone challenges it, as with any module whose answer turns false.
    function test_erc8004Eligibility_rentalKeepsTheBondOnlyIfNobodyLooks() public {
        AgentRegistryMock ids = new AgentRegistryMock();
        ERC8004Eligibility mod = newModule(ids);
        FlashLender lender = new FlashLender(ids);
        uint256 agent = ids.mint(address(lender));
        bytes32 id = formWith(openSpecWithWorkerModule(address(mod)), defaultObjective());
        admitAndAccept(id, coord, ROLE_COORD);
        // nobody looks: three loans, a seat, and the whole bond back
        Borrower b = new Borrower(ids, mod, reg, lender, CHARTER1);
        vm.deal(address(b), 1 ether);
        b.borrowAndDeclare(agent, id);
        vm.warp(block.timestamp + MATURITY);
        b.borrowJoinAndRequestWithdrawal(agent, id);
        assertEq(uint8(status(id, address(b))), uint8(T.MemberStatus.ACTIVE));
        vm.warp(block.timestamp + MATURITY);
        vm.expectRevert("ERC8004Eligibility: not held");
        b.completeWithdrawal(id);
        b.borrowAndCompleteWithdrawal(agent, id);
        assertEq(address(b).balance, 1 ether, "unwatched, the rental cost nothing");
        assertEq(address(mod).balance, 0);
        (bool ev, bool ok) = reg.challenge(id, address(b));
        assertTrue(ev); assertFalse(ok);
        assertEq(uint8(status(id, address(b))), uint8(T.MemberStatus.SUSPENDED));
        // someone looks during the withdrawal window: paid the tip, and the bond is forfeit
        Borrower c = new Borrower(ids, mod, reg, lender, CHARTER1);
        vm.deal(address(c), 1 ether);
        c.borrowAndDeclare(agent, id);
        vm.warp(block.timestamp + MATURITY);
        c.borrowJoinAndRequestWithdrawal(agent, id);
        assertEq(uint8(status(id, address(c))), uint8(T.MemberStatus.ACTIVE));
        vm.prank(stranger);
        mod.voidDeclaration(id, address(c));
        assertEq(stranger.balance, TIP);
        assertEq(mod.forfeited(), BOND - TIP);
        vm.warp(block.timestamp + MATURITY);
        vm.expectRevert("ERC8004Eligibility: no withdrawal requested");
        c.borrowAndCompleteWithdrawal(agent, id);
        assertEq(address(c).balance, 1 ether - BOND, "watched, the rental cost the bond");
        // and voiding its own declaration would have returned no more than the tip
        Borrower d = new Borrower(ids, mod, reg, lender, CHARTER1);
        vm.deal(address(d), 1 ether);
        d.borrowAndDeclare(agent, id);
        d.selfVoid(id);
        assertEq(address(d).balance, 1 ether - BOND + TIP);
    }

    /// Revision 2.3, the reviewer's reinstatement path: a member that held its agent through the
    /// maturity lets it go and is suspended; before anyone voids, it borrows the agent back for one
    /// transaction and challenges itself back to ACTIVE. Under v0.4 as first drafted it could then
    /// void its own declaration and take the whole bond back; now that returns the tip, and the bond
    /// comes back only through a withdrawal that leaves the declaration voidable for a maturity.
    function test_erc8004Eligibility_selfVoidAfterBorrowedReinstatementReturnsTheTip() public {
        AgentRegistryMock ids = new AgentRegistryMock();
        ERC8004Eligibility mod = newModule(ids);
        FlashLender lender = new FlashLender(ids);
        Borrower b = new Borrower(ids, mod, reg, lender, CHARTER1);
        uint256 agent = ids.mint(address(b));
        vm.deal(address(b), 1 ether);
        uint256 funds = address(b).balance;
        bytes32 id = formWith(openSpecWithWorkerModule(address(mod)), defaultObjective());
        admitAndAccept(id, coord, ROLE_COORD);
        b.act(agent, 1, id); // declare while holding
        vm.warp(block.timestamp + MATURITY);
        b.act(agent, 2, id); // join
        assertEq(uint8(status(id, address(b))), uint8(T.MemberStatus.ACTIVE));
        b.giveTo(address(lender), agent); // lets the agent go, declaration standing
        reg.challenge(id, address(b));
        assertEq(uint8(status(id, address(b))), uint8(T.MemberStatus.SUSPENDED));
        b.borrowAndChallengeSelf(agent, id);
        assertEq(uint8(status(id, address(b))), uint8(T.MemberStatus.ACTIVE));
        b.selfVoid(id);
        assertEq(address(b).balance, funds - BOND + TIP, "voiding its own declaration returned the tip");
        assertEq(mod.forfeited(), BOND - TIP);
    }

    /// Revision 2.3: a void moves value on the strength of a read, so a starved read is not evidence
    /// of a lapse — whether the owner lookup is the costly one, the wallet lookup is (a holder through
    /// the wallet), or the registry catches its own starved lookup and answers `address(0)`. Each
    /// sweep finds gas limits at which the read is starved and limits at which it is answered, and
    /// none at which a holder's declaration is voided.
    function test_erc8004Eligibility_starvedReadsAreNoLapse() public {
        bytes memory unevaluable = abi.encodeWithSignature("Error(string)", "ERC8004Eligibility: unevaluable");
        bytes memory stillHeld = abi.encodeWithSignature("Error(string)", "ERC8004Eligibility: still held");
        // the owner lookup is costly; w1 owns agent 3
        CostlyIdentity costlyOwner = new CostlyIdentity(2_000, true);
        costlyOwner.set(3, w1, address(0));
        _sweepVoid(newModuleDeclared(costlyOwner, w1, 3), w1, unevaluable, stillHeld);
        // the wallet lookup is costly; stranger owns agent 4, w2 is its wallet
        CostlyIdentity costlyWallet = new CostlyIdentity(2_000, false);
        costlyWallet.set(4, stranger, w2);
        _sweepVoid(newModuleDeclared(costlyWallet, w2, 4), w2, unevaluable, stillHeld);
        // the registry catches its own costly lookup and answers address(0) when starved
        CostlyLookup lookup = new CostlyLookup(2_000);
        lookup.set(5, w3);
        _sweepVoid(newModuleDeclared(new CatchingIdentity(lookup), w3, 5), w3, unevaluable, stillHeld);
    }

    function newModuleDeclared(IERC8004Identity ids, address account, uint256 agentId) internal returns (ERC8004Eligibility mod) {
        mod = newModule(ids);
        vm.deal(account, BOND);
        vm.prank(account);
        mod.declareAgent{value: BOND, gas: 10_000_000}(SID, agentId);
    }

    function _sweepVoid(ERC8004Eligibility mod, address holder, bytes memory unevaluable, bytes memory stillHeld) internal {
        uint256 starved;
        uint256 answered;
        for (uint256 g = 100_000; g <= 3_000_000; g += 50_000) {
            vm.prank(stranger);
            (bool ok, bytes memory ret) = address(mod).call{gas: g}(abi.encodeCall(mod.voidDeclaration, (SID, holder)));
            assertFalse(ok, "a holder's declaration was voided");
            if (keccak256(ret) == keccak256(unevaluable)) starved++;
            if (keccak256(ret) == keccak256(stillHeld)) answered++;
            assertTrue(declared(mod, SID, holder));
        }
        assertGt(starved, 0, "the sweep never starved the read");
        assertGt(answered, 0, "the sweep never let the read answer");
        assertEq(address(mod).balance, BOND);
    }

    /// Revision 2.3: a registry whose reads fail — paused, or broken by an upgrade — is "unknown",
    /// not "nobody holds the agent". Nobody is suspended, no bond is taken, no withdrawal proceeds and
    /// `expel` refuses; when the registry answers again, everything resumes.
    function test_erc8004Eligibility_registryOutageSuspendsNobody() public {
        AgentRegistryMock ids = new AgentRegistryMock();
        ERC8004Eligibility mod = newModule(ids);
        uint256 agent = ids.mint(w1);
        bytes32 id = formWith(specWithWorkerModule(address(mod)), defaultObjective());
        declare(mod, w1, id, agent);
        vm.warp(block.timestamp + MATURITY);
        admitAndAccept(id, coord, ROLE_COORD);
        admitAndAccept(id, w1, ROLE_WORKER);
        reg.activate(id);
        ids.setPaused(true);
        vm.expectRevert("ERC8004Eligibility: unevaluable");
        mod.isEligible(id, ROLE_WORKER, w1);
        (bool ev, bool ok) = reg.challenge(id, w1);
        assertFalse(ev); assertFalse(ok);
        assertEq(uint8(status(id, w1)), uint8(T.MemberStatus.ACTIVE));
        vm.prank(stranger);
        vm.expectRevert("ERC8004Eligibility: unevaluable");
        mod.voidDeclaration(id, w1);
        vm.prank(w1);
        vm.expectRevert("ERC8004Eligibility: unevaluable");
        mod.requestWithdrawal(id);
        // a member suspended on an answer, then an outage when the grace period ends: expel refuses
        ids.setPaused(false);
        vm.prank(w1);
        ids.transfer(w2, agent);
        reg.challenge(id, w1);
        assertEq(uint8(status(id, w1)), uint8(T.MemberStatus.SUSPENDED));
        vm.prank(w2);
        ids.transfer(w1, agent); // back before anyone voided
        ids.setPaused(true);
        vm.warp(block.timestamp + DAY + 1);
        vm.expectRevert(SAI_Unevaluable.selector);
        reg.expel(id, w1);
        // the registry answers again: the member, holding its agent, is reinstated by anyone's expel
        ids.setPaused(false);
        vm.prank(stranger);
        reg.expel(id, w1);
        assertEq(uint8(status(id, w1)), uint8(T.MemberStatus.ACTIVE));
        assertEq(address(mod).balance, BOND);
    }

    /// Revision 2.3: an agent that no longer exists is held by nobody, whatever its wallet entry
    /// still says. The registry's own nonexistence report is an answer; the declaration is voidable
    /// and the account is free to declare another agent.
    function test_erc8004Eligibility_nonexistentAgentIsHeldByNobody() public {
        AgentRegistryMock ids = new AgentRegistryMock();
        ERC8004Eligibility mod = newModule(ids);
        uint256 agent = ids.mint(w1); // owner and wallet are w1
        declare(mod, w1, SID, agent);
        vm.warp(block.timestamp + MATURITY);
        assertTrue(mod.isEligible(SID, ROLE_WORKER, w1));
        vm.prank(w1);
        ids.burn(agent); // the wallet entry is left behind
        assertEq(ids.getAgentWallet(agent), w1);
        assertFalse(mod.isEligible(SID, ROLE_WORKER, w1));
        vm.prank(w1);
        vm.expectRevert("ERC8004Eligibility: not held");
        mod.requestWithdrawal(SID);
        vm.prank(stranger);
        mod.voidDeclaration(SID, w1);
        assertEq(stranger.balance, TIP);
        uint256 other = ids.mint(w1);
        declare(mod, w1, SID, other);
        assertEq(agentOf(mod, SID, w1), other);
    }

    function test_assertionLevelEligibility() public {
        AssertionsMock kya = new AssertionsMock();
        bytes32 scheme = keccak256("scheme");
        address[] memory issuers = new address[](1); issuers[0] = judge;
        AssertionLevelEligibility mod = new AssertionLevelEligibility(kya, scheme, 2, issuers);
        assertEq(mod.issuers().length, 1);
        kya.set(scheme, w1, 1);
        assertFalse(mod.isEligible(bytes32(0), bytes32(0), w1));
        kya.set(scheme, w1, 3);
        assertTrue(mod.isEligible(bytes32(0), bytes32(0), w1));
        bytes32 id = formWith(specWithWorkerModule(address(mod)), defaultObjective());
        admitAndAccept(id, coord, ROLE_COORD);
        admitAndAccept(id, w1, ROLE_WORKER);
        reg.activate(id);
        kya.set(scheme, w1, 0); // revoked
        (, bool ok) = reg.challenge(id, w1);
        assertFalse(ok);
        assertEq(uint8(status(id, w1)), uint8(T.MemberStatus.SUSPENDED));
    }

    function test_identityStateEligibility() public {
        IdentityStateMock aid = new IdentityStateMock();
        IdentityStateEligibility mod = new IdentityStateEligibility(aid);
        aid.set(w1, 1); // ACTIVE
        assertTrue(mod.isEligible(bytes32(0), bytes32(0), w1));
        bytes32 id = formWith(specWithWorkerModule(address(mod)), defaultObjective());
        admitAndAccept(id, coord, ROLE_COORD);
        admitAndAccept(id, w1, ROLE_WORKER);
        reg.activate(id);
        aid.set(w1, 2); // STALE
        (, bool ok) = reg.challenge(id, w1);
        assertFalse(ok);
        assertEq(uint8(status(id, w1)), uint8(T.MemberStatus.SUSPENDED));
        aid.set(w1, 3); // RETIRED: expulsion after the grace period
        vm.warp(block.timestamp + DAY + 1);
        reg.expel(id, w1);
        assertEq(uint8(exitReason(id, w1)), uint8(T.ExitReason.INELIGIBLE));
    }

    function test_compositeEligibility() public {
        AllowlistEligibility a = new AllowlistEligibility(address(this));
        AllowlistEligibility b = new AllowlistEligibility(address(this));
        IEligibility[] memory mods = new IEligibility[](2);
        mods[0] = a; mods[1] = b;
        CompositeEligibility all = new CompositeEligibility(mods, true);
        CompositeEligibility any = new CompositeEligibility(mods, false);
        assertEq(all.moduleCount(), 2);
        a.setAllowed(w1, true);
        assertFalse(all.isEligible(bytes32(0), bytes32(0), w1));
        assertTrue(any.isEligible(bytes32(0), bytes32(0), w1));
        b.setAllowed(w1, true);
        assertTrue(all.isEligible(bytes32(0), bytes32(0), w1));
        assertFalse(any.isEligible(bytes32(0), bytes32(0), w2));
        vm.expectRevert("Composite: no modules");
        new CompositeEligibility(new IEligibility[](0), true);
    }

    /// Revision 2.3: a composite asks every part, and a part that cannot tell decides nothing unless
    /// nothing else decides. A pending part no longer hides a definite `false` from a conjunction or
    /// a definite `true` from a disjunction, whatever the order of the parts.
    function test_compositeAnswersThreeValued() public {
        PendingModule p = new PendingModule();
        p.set(w1, true, false); // cannot tell yet about w1
        AllowlistEligibility yes = new AllowlistEligibility(address(this));
        yes.setAllowed(w1, true);
        AllowlistEligibility no = new AllowlistEligibility(address(this));
        IEligibility[] memory pNo = new IEligibility[](2);
        pNo[0] = IEligibility(address(p)); pNo[1] = no;
        IEligibility[] memory pYes = new IEligibility[](2);
        pYes[0] = IEligibility(address(p)); pYes[1] = yes;
        CompositeEligibility allPNo = new CompositeEligibility(pNo, true);
        CompositeEligibility allPYes = new CompositeEligibility(pYes, true);
        CompositeEligibility anyPYes = new CompositeEligibility(pYes, false);
        CompositeEligibility anyPNo = new CompositeEligibility(pNo, false);
        assertFalse(allPNo.isEligible(bytes32(0), bytes32(0), w1), "a definite false decides a conjunction");
        vm.expectRevert("Composite: a module cannot tell");
        allPYes.isEligible(bytes32(0), bytes32(0), w1);
        assertTrue(anyPYes.isEligible(bytes32(0), bytes32(0), w1), "a definite true decides a disjunction");
        vm.expectRevert("Composite: a module cannot tell");
        anyPNo.isEligible(bytes32(0), bytes32(0), w1);
        // in a swarm: the conjunction with a definite false suspends; with only a pending part it cannot
        bytes32 id = formWith(specWithWorkerModule(address(allPYes)), defaultObjective());
        p.set(w1, false, true);
        admitAndAccept(id, coord, ROLE_COORD);
        admitAndAccept(id, w1, ROLE_WORKER);
        p.set(w1, true, false);
        (bool ev, bool ok) = reg.challenge(id, w1);
        assertFalse(ev); assertFalse(ok);
        assertEq(uint8(status(id, w1)), uint8(T.MemberStatus.ACTIVE));
        yes.setAllowed(w1, false);
        (ev, ok) = reg.challenge(id, w1);
        assertTrue(ev); assertFalse(ok);
        assertEq(uint8(status(id, w1)), uint8(T.MemberStatus.SUSPENDED));
    }

    function test_allowlistOwnership() public {
        AllowlistEligibility a = new AllowlistEligibility(coord);
        vm.expectRevert("Allowlist: not owner");
        a.setAllowed(w1, true);
        vm.prank(coord);
        a.setOwner(w2);
        vm.prank(w2);
        a.setAllowed(w1, true);
        assertTrue(a.allowed(w1));
    }
}
