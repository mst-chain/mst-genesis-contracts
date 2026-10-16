import fileinput
import os
import re
import shutil
import subprocess

import jinja2
import typer
from typing_extensions import Annotated
from web3 import Web3

work_dir = os.getcwd()
if work_dir.endswith("scripts"):
    work_dir = work_dir[:-8]

network: str
chain_id: int
hex_chain_id: str

main = typer.Typer()


def backup_file(source, destination):
    try:
        shutil.copyfile(source, destination)
    except FileNotFoundError:
        print(f"Source file '{source}' not found.")
    except PermissionError:
        print(f"Permission error: Unable to copy file '{source}' to '{destination}'.")
    except Exception as e:
        print(f"An error occurred: {e}")


def insert(contract, pattern, ins):
    pattern = re.compile(pattern)
    filepath = os.path.join(work_dir, "contracts", contract)

    found = False
    with fileinput.FileInput(filepath, inplace=True) as file:
        for line in file:
            if not found and pattern.search(line):
                print(ins)
                found = True
            print(line, end="")

    if not found:
        raise Exception(f"{pattern} not found")


def replace(contract, pattern, repl, count=1):
    pattern = re.compile(pattern)
    filepath = os.path.join(work_dir, "contracts", contract)

    with open(filepath, "r") as f:
        content = f.read()

    if pattern.search(content):
        content = pattern.sub(repl, content, count=count)
    else:
        raise Exception(f"{pattern} not found")

    with open(filepath, "w") as f:
        f.write(content)


def replace_parameter(contract, parameter, value):
    pattern = f"{parameter} =[^;]*;"
    repl = f"{parameter} = {value};"

    replace(contract, pattern, repl)


def convert_chain_id(int_chain_id: int):
    try:
        hex_representation = hex(int_chain_id)[2:]
        padded_hex = hex_representation.zfill(4)
        return padded_hex
    except Exception as e:
        print(f"Error converting {int_chain_id} to hex: {e}")
        return None


def generate_from_template(data, template_file, output_file):
    template_loader = jinja2.FileSystemLoader(work_dir)
    template_env = jinja2.Environment(loader=template_loader, autoescape=True)

    template = template_env.get_template(template_file)
    result_string = template.render(data)

    output_path = os.path.join(work_dir, output_file)
    with open(output_path, "w") as output_file:
        output_file.write(result_string)


def generate_cross_chain(init_batch_size="50"):
    contract = "CrossChain.sol"
    backup_file(
        os.path.join(work_dir, "contracts", contract), os.path.join(work_dir, "contracts", contract[:-4] + ".bak")
    )

    replace_parameter(contract, "uint256 public constant CROSS_CHAIN_KEY_PREFIX", f"0x01{hex_chain_id}00")
    replace_parameter(contract, "uint256 public constant INIT_BATCH_SIZE", f"{init_batch_size}")


def generate_relayer_hub(whitelist_1, whitelist_2):
    contract = "RelayerHub.sol"
    backup_file(
        os.path.join(work_dir, "contracts", contract), os.path.join(work_dir, "contracts", contract[:-4] + ".bak")
    )

    replace_parameter(contract, "address public constant WHITELIST_1", f"{whitelist_1}")
    replace_parameter(contract, "address public constant WHITELIST_2", f"{whitelist_2}")

    if network == "dev" or network == "mainnet":
        replace(contract, r"function whitelistInit\(\) external", "function whitelistInit() public")
        insert(contract, "alreadyInit = true;", "\t\twhitelistInit();")


def generate_slash_indicator(misdemeanor_threshold, felony_threshold, init_felony_slash_scope):
    contract = "SlashIndicator.sol"
    backup_file(
        os.path.join(work_dir, "contracts", contract), os.path.join(work_dir, "contracts", contract[:-4] + ".bak")
    )

    replace_parameter(contract, "uint256 public constant MISDEMEANOR_THRESHOLD", f"{misdemeanor_threshold}")
    replace_parameter(contract, "uint256 public constant FELONY_THRESHOLD", f"{felony_threshold}")
    replace_parameter(contract, "uint256 public constant INIT_FELONY_SLASH_SCOPE", f"{init_felony_slash_scope}")

    if network == "dev" or network == "mainnet":
        insert(contract, "alreadyInit = true;", "\t\tenableMaliciousVoteSlash = true;")


def generate_stake_hub(
    breathe_block_interval, init_bc_consensus_addresses, init_bc_vote_addresses, max_elected_validators, unbond_period,
    downtime_jail_time, felony_jail_time, stake_hub_protector
):
    contract = "BC_fusion/StakeHub.sol"
    backup_file(
        os.path.join(work_dir, "contracts", contract), os.path.join(work_dir, "contracts", contract[:-4] + ".bak")
    )

    replace_parameter(contract, "uint256 public constant BREATHE_BLOCK_INTERVAL", f"{breathe_block_interval}")
    replace_parameter(contract, "bytes private constant INIT_BC_CONSENSUS_ADDRESSES", f"{init_bc_consensus_addresses}")
    replace_parameter(contract, "bytes private constant INIT_BC_VOTE_ADDRESSES", f"{init_bc_vote_addresses}")

    replace(contract, r"maxElectedValidators = .*;", f"maxElectedValidators = {max_elected_validators};")
    replace(contract, r"unbondPeriod = .*;", f"unbondPeriod = {unbond_period};")
    replace(contract, r"downtimeJailTime = .*;", f"downtimeJailTime = {downtime_jail_time};")
    replace(contract, r"felonyJailTime = .*;", f"felonyJailTime = {felony_jail_time};")
    replace(contract, r"__Protectable_init_unchained\(.*\);", f"__Protectable_init_unchained({stake_hub_protector});")


def generate_governor(
    block_interval, init_voting_delay, init_voting_period, init_proposal_threshold, init_quorum_numerator,
    propose_start_threshold, init_min_period_after_quorum, governor_protector
):
    contract = "BC_fusion/BSCGovernor.sol"
    backup_file(
        os.path.join(work_dir, "contracts", contract), os.path.join(work_dir, "contracts", contract[:-4] + ".bak")
    )

    replace_parameter(contract, "uint256 private constant BLOCK_INTERVAL", f"{block_interval}")
    replace_parameter(contract, "uint256 private constant INIT_VOTING_DELAY", f"{init_voting_delay}")
    replace_parameter(contract, "uint256 private constant INIT_VOTING_PERIOD", f"{init_voting_period}")
    replace_parameter(contract, "uint256 private constant INIT_PROPOSAL_THRESHOLD", f"{init_proposal_threshold}")
    replace_parameter(contract, "uint256 private constant INIT_QUORUM_NUMERATOR", f"{init_quorum_numerator}")
    replace_parameter(
        contract, "uint256 private constant PROPOSE_START_GOVBNB_SUPPLY_THRESHOLD", f"{propose_start_threshold}"
    )
    replace_parameter(
        contract, "uint64 private constant INIT_MIN_PERIOD_AFTER_QUORUM", f"{init_min_period_after_quorum}"
    )
    replace(contract, r"__Protectable_init_unchained\(.*\);", f"__Protectable_init_unchained({governor_protector});")


def generate_timelock(init_minimal_delay):
    contract = "BC_fusion/BSCTimelock.sol"
    backup_file(
        os.path.join(work_dir, "contracts", contract), os.path.join(work_dir, "contracts", contract[:-4] + ".bak")
    )

    replace_parameter(contract, "uint256 private constant INIT_MINIMAL_DELAY", f"{init_minimal_delay}")


def generate_system():
    contract = "System.sol"
    backup_file(
        os.path.join(work_dir, "contracts", contract), os.path.join(work_dir, "contracts", contract[:-4] + ".bak")
    )

    replace_parameter(contract, "uint16 public constant bscChainID", f"0x{hex_chain_id}")


def generate_system_reward():
    contract = "SystemReward.sol"
    backup_file(
        os.path.join(work_dir, "contracts", contract), os.path.join(work_dir, "contracts", contract[:-4] + ".bak")
    )

    insert(contract, "numOperator = 2;", "\t\t\toperators[VALIDATOR_CONTRACT_ADDR] = true;")
    insert(contract, "numOperator = 2;", "\t\t\toperators[SLASH_CONTRACT_ADDR] = true;")
    replace(contract, "numOperator = 2;", "numOperator = 4;")


def generate_tendermint_light_client(init_consensus_state_bytes, init_reward_for_validator_ser_change="1e16"):
    contract = "TendermintLightClient.sol"
    backup_file(
        os.path.join(work_dir, "contracts", contract), os.path.join(work_dir, "contracts", contract[:-4] + ".bak")
    )

    replace_parameter(
        contract, "bytes public constant INIT_CONSENSUS_STATE_BYTES", f"hex\"{init_consensus_state_bytes}\""
    )
    replace_parameter(
        contract, "uint256 public constant INIT_REWARD_FOR_VALIDATOR_SER_CHANGE",
        f"{init_reward_for_validator_ser_change}"
    )


def generate_token_hub(lock_period_for_token_recover):
    contract = "TokenHub.sol"
    backup_file(
        os.path.join(work_dir, "contracts", contract), os.path.join(work_dir, "contracts", contract[:-4] + ".bak")
    )

    replace_parameter(
        contract, "uint256 public constant LOCK_PERIOD_FOR_TOKEN_RECOVER", f"{lock_period_for_token_recover}"
    )


def generate_token_recover_portal(source_chain_id, token_recover_portal_protector):
    contract = "BC_fusion/TokenRecoverPortal.sol"
    backup_file(
        os.path.join(work_dir, "contracts", contract), os.path.join(work_dir, "contracts", contract[:-4] + ".bak")
    )

    replace_parameter(contract, "string public constant SOURCE_CHAIN_ID", f"\"{source_chain_id}\"")
    replace(
        contract, r"__Protectable_init_unchained\(.*\);",
        f"__Protectable_init_unchained({token_recover_portal_protector});"
    )


def generate_validator_set(init_validator_set_bytes, init_burn_ratio, epoch):
    contract = "BSCValidatorSet.sol"
    backup_file(
        os.path.join(work_dir, "contracts", contract), os.path.join(work_dir, "contracts", contract[:-4] + ".bak")
    )

    replace_parameter(contract, "uint256 public constant INIT_BURN_RATIO", f"{init_burn_ratio}")
    replace_parameter(contract, "bytes public constant INIT_VALIDATORSET_BYTES", f"hex\"{init_validator_set_bytes}\"")
    replace_parameter(contract, "uint256 public constant EPOCH", f"{epoch}")

    insert(
        contract, r"for \(uint256 i; i < validatorSetPkg\.validatorSet\.length; \+\+i\)",
        "\t\tValidatorExtra memory validatorExtra;"
    )
    insert(
        contract, r"currentValidatorSet\.push\(validatorSetPkg.validatorSet\[i\]\);",
        "\t\t\tvalidatorExtraSet.push(validatorExtra);"
    )
    insert(
        contract, r"currentValidatorSet\.push\(validatorSetPkg.validatorSet\[i\]\);",
        "\t\t\tvalidatorExtraSet[i].voteAddress=validatorSetPkg.voteAddrs[i];"
    )

    if network == "dev" or network == "mainnet":    
        replace(
            contract,
            r"handleSynPackage\(\s*uint8,\s*bytes calldata msgBytes\s*\) external override onlyInit onlyCrossChainContract initValidatorExtraSet",
            "handleSynPackage(uint8, bytes calldata msgBytes) external override onlyInit initValidatorExtraSet"
        )


def generate_gov_hub():
    contract = "GovHub.sol"
    backup_file(
        os.path.join(work_dir, "contracts", contract), os.path.join(work_dir, "contracts", contract[:-4] + ".bak")
    )

    if network == "dev" or network == "mainnet":
        replace(
            contract, r"handleSynPackage\(\s*uint8,\s*bytes calldata msgBytes\s*\) external override onlyCrossChainContract",
            "handleSynPackage(uint8, bytes calldata msgBytes) external override"
        )


def generate_genesis():
    subprocess.run(["forge", "build"], cwd=work_dir, check=True)
    subprocess.run(["node", "scripts/generate-genesis.js", "--chainId", f"{chain_id}"], cwd=work_dir, check=True)


@main.command(help="Generate contracts for MST mainnet")
def mainnet():
    global network, chain_id, hex_chain_id
    network = "mainnet"
    chain_id = 4646
    hex_chain_id = convert_chain_id(chain_id)

    # mainnet init data
    init_consensus_bytes = "42696e616e63652d436861696e2d4e696c650000000000000000000000000000000000000000000229eca254b3859bffefaf85f4c95da9fbd26527766b784272789c30ec56b380b6eb96442aaab207bc59978ba3dd477690f5c5872334fc39e627723daa97e441e88ba4515150ec3182bc82593df36f8abb25a619187fcfab7e552b94e64ed2deed000000e8d4a51000"
    init_burn_ratio = "1000"
    init_validator_set_bytes = "f901e880f901e4f87794a86714aff5810415911ad13001f6f10c0532ae3494a86714aff5810415911ad13001f6f10c0532ae3494a86714aff5810415911ad13001f6f10c0532ae348601d1a94a2000b0ab4c4d571a87fc5e163011863517a0a8aaa116ec8c3fcd46f55d1e7907099f88122d10fc565f10e6bb4df707acb7b1a5f87794e9cce27e1a7505c0575415dc6bf9633e77eb1da594e9cce27e1a7505c0575415dc6bf9633e77eb1da594e9cce27e1a7505c0575415dc6bf9633e77eb1da58601d1a94a2000b08eba129a196824aac0ace669171d9ea6baa4f33378f1ea7f7ec8fe71e1e3af2c6d9d0ca0d434c27b6162aff502175d8ef8779451615468bde1591f9e2f5f3a88904845a272bcf49451615468bde1591f9e2f5f3a88904845a272bcf49451615468bde1591f9e2f5f3a88904845a272bcf48601d1a94a2000b08115e59dd5991103d006caf3a248655a21d9297abf9e827e2c9f269dc9be6039bcfed7919642f17d4232306d33c515edf877941525bdb784a08fa6937def482f7bc749f87390a9941525bdb784a08fa6937def482f7bc749f87390a9941525bdb784a08fa6937def482f7bc749f87390a98601d1a94a2000b0803179a7d1c4e78276ea833d1a08b972808ac741a797c6bf7744b0f8c51cf75e6c246a0493a18f11ca5fe195bead3d01"
    whitelist_1 = "0xA93c8f6922159954E26C6C6011d3ED7dd166E25D"
    whitelist_2 = "0x316b2Fa7C8a2ab7E21110a4B3f58771C01A71344"
    source_chain_id = "Binance-Chain-Ganges"

    epoch = "200"
    block_interval = "3 seconds"
    breathe_block_interval = "10 minutes"
    max_elected_validators = "45"
    unbond_period = "2 minutes"
    downtime_jail_time = "2 minutes"
    felony_jail_time = "3 minutes"
    init_felony_slash_scope = "60"
    misdemeanor_threshold = "50"
    felony_threshold = "150"
    init_voting_delay = "1 minutes / BLOCK_INTERVAL"
    init_voting_period = "2 minutes / BLOCK_INTERVAL"
    init_proposal_threshold = "200 ether"
    init_quorum_numerator = "10"
    propose_start_threshold = "10_000_000 ether"
    init_min_period_after_quorum = "uint64(1 minutes / BLOCK_INTERVAL)"
    init_minimal_delay = "1 minutes"
    lock_period_for_token_recover = "7 days"

    init_bc_consensus_addresses = 'hex"00000000000000000000000000000000000000000000000000000000000000200000000000000000000000000000000000000000000000000000000000000003000000000000000000000000f39fd6e51aad88f6f4ce6ab8827279cfffb9226600000000000000000000000070997970c51812dc3a010c7d01b50e0d17dc79c80000000000000000000000003c44cdddb6a900fa2b585dd299e03d12fa4293bc"'
    init_bc_vote_addresses = 'hex"00000000000000000000000000000000000000000000000000000000000000200000000000000000000000000000000000000000000000000000000000000003000000000000000000000000000000000000000000000000000000000000006000000000000000000000000000000000000000000000000000000000000000c000000000000000000000000000000000000000000000000000000000000001200000000000000000000000000000000000000000000000000000000000000030b86b3146bdd2200b1dbdb1cea5e40d3451c028cbb4fb03b1826f7f2d82bee76bbd5cd68a74a16a7eceea093fd5826b9200000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000003087ce273bb9b51fd69e50de7a8d9a99cfb3b1a5c6a7b85f6673d137a5a2ce7df3d6ee4e6d579a142d58b0606c4a7a1c27000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000030a33ac14980d85c0d154c5909ebf7a11d455f54beb4d5d0dc1d8b3670b9c4a6b6c450ee3d623ecc48026f09ed1f0b5c1200000000000000000000000000000000"'
    stake_hub_protector = "0xA93c8f6922159954E26C6C6011d3ED7dd166E25D"
    governor_protector = "0xA93c8f6922159954E26C6C6011d3ED7dd166E25D"
    token_recover_portal_protector = "address(0xdEaD)"

    generate_system()
    generate_cross_chain()
    generate_system_reward()
    generate_gov_hub()
    generate_slash_indicator(misdemeanor_threshold, felony_threshold, init_felony_slash_scope)
    generate_relayer_hub(whitelist_1, whitelist_2)
    generate_tendermint_light_client(init_consensus_bytes)
    generate_validator_set(init_validator_set_bytes, init_burn_ratio, epoch)
    generate_token_recover_portal(source_chain_id, token_recover_portal_protector)
    generate_stake_hub(
        breathe_block_interval, init_bc_consensus_addresses, init_bc_vote_addresses, max_elected_validators,
        unbond_period, downtime_jail_time, felony_jail_time, stake_hub_protector
    )
    generate_governor(
        block_interval, init_voting_delay, init_voting_period, init_proposal_threshold, init_quorum_numerator,
        propose_start_threshold, init_min_period_after_quorum, governor_protector
    )
    generate_timelock(init_minimal_delay)
    generate_token_hub(lock_period_for_token_recover)

    generate_genesis()
    print("Generate genesis of mainnet successfully")


@main.command(help="Generate contracts for MST testnet")
def testnet():
    global network, chain_id, hex_chain_id
    network = "testnet"
    chain_id = 54635
    hex_chain_id = convert_chain_id(chain_id)

    # testnet init data
    init_consensus_bytes = "0000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
    init_burn_ratio = "1000"
    init_validator_set_bytes = "f8e980f8e6f87194a936d437d7b83515733e253d7efbe58ad954a20394a936d437d7b83515733e253d7efbe58ad954a20394a936d437d7b83515733e253d7efbe58ad954a20364b0b41a330afa754dbf21162c95c06fa405ea80c636531d191f983acd101d48e4f376d2bf5fbbdb3cf5fcde9de7667f0f51f87194615b191377a7b8e3e3ceeaa4ee8340a3b49ff1aa94615b191377a7b8e3e3ceeaa4ee8340a3b49ff1aa94615b191377a7b8e3e3ceeaa4ee8340a3b49ff1aa64b08c57a37aba9daaf9479e965ba577f4f2cf00ea949715b75ed2719359fc1c75f06ced71536579a5ed300bf03310c7ff74"
    whitelist_1 = "address(0xdEaD)"
    whitelist_2 = "address(0xdEaD)"
    source_chain_id = "Binance-Chain-Ganges"

    epoch = "200"
    block_interval = "3 seconds"
    breathe_block_interval = "1 days"
    max_elected_validators = "9"
    unbond_period = "7 days"
    downtime_jail_time = "2 days"
    felony_jail_time = "5 days"
    init_felony_slash_scope = "28800"
    misdemeanor_threshold = "50"
    felony_threshold = "150"
    init_voting_delay = "0 hours / BLOCK_INTERVAL"
    init_voting_period = "1 days / BLOCK_INTERVAL"
    init_proposal_threshold = "100 ether"
    init_quorum_numerator = "10"
    propose_start_threshold = "10_000_000 ether"
    init_min_period_after_quorum = "uint64(1 hours / BLOCK_INTERVAL)"
    init_minimal_delay = "6 hours"
    lock_period_for_token_recover = "1 days"

    init_bc_consensus_addresses = 'hex"00000000000000000000000000000000000000000000000000000000000000200000000000000000000000000000000000000000000000000000000000000000"'
    init_bc_vote_addresses = 'hex"00000000000000000000000000000000000000000000000000000000000000200000000000000000000000000000000000000000000000000000000000000000"'
    stake_hub_protector = "0x439B725632E50E88fac0EA0d9600EBCAFc27c6Af"
    governor_protector = "0x439B725632E50E88fac0EA0d9600EBCAFc27c6Af"
    token_recover_portal_protector = "address(0xdEaD)"

    generate_system()
    generate_cross_chain()
    generate_system_reward()
    generate_gov_hub()
    generate_slash_indicator(misdemeanor_threshold, felony_threshold, init_felony_slash_scope)
    generate_relayer_hub(whitelist_1, whitelist_2)
    generate_tendermint_light_client(init_consensus_bytes)
    generate_validator_set(init_validator_set_bytes, init_burn_ratio, epoch)
    generate_token_recover_portal(source_chain_id, token_recover_portal_protector)
    generate_stake_hub(
        breathe_block_interval, init_bc_consensus_addresses, init_bc_vote_addresses, max_elected_validators,
        unbond_period, downtime_jail_time, felony_jail_time, stake_hub_protector
    )
    generate_governor(
        block_interval, init_voting_delay, init_voting_period, init_proposal_threshold, init_quorum_numerator,
        propose_start_threshold, init_min_period_after_quorum, governor_protector
    )
    generate_timelock(init_minimal_delay)
    generate_token_hub(lock_period_for_token_recover)

    generate_genesis()
    print("Generate genesis of testnet successfully")


@main.command(help="Generate contracts for dev environment")
def dev(
    dev_chain_id: int = 714,
    init_consensus_bytes:
    str = "0000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000",
    init_burn_ratio: Annotated[str, typer.Option(help="init burn ratio of BscValidatorSet")] = "1000",
    whitelist_1: Annotated[
        str, typer.Option(help="whitelist relayer1's address")] = "address(0xdEaD)",
    whitelist_2: Annotated[
        str, typer.Option(help="whitelist relayer2's address")] = "address(0xdEaD)",
    source_chain_id: Annotated[
        str, typer.Option(help="source chain id of the token recover portal")] = "Binance-Chain-Ganges",
    init_bc_consensus_addresses:
    str = 'hex"00000000000000000000000000000000000000000000000000000000000000200000000000000000000000000000000000000000000000000000000000000000"',
    init_bc_vote_addresses:
    str = 'hex"00000000000000000000000000000000000000000000000000000000000000200000000000000000000000000000000000000000000000000000000000000000"',
    stake_hub_protector: Annotated[str, typer.Option(help="assetProtector of StakeHub")] = "address(0xdEaD)",
    governor_protector: Annotated[str, typer.Option(help="governorProtector of BSCGovernor")] = "address(0xdEaD)",
    token_recover_portal_protector: Annotated[str,
                                              typer.Option(help="protector of TokenRecoverPortal")] = "address(0xdEaD)",
    epoch: str = "200",
    block_interval: Annotated[str, typer.Option(help="block interval of Parlia")] = "3 seconds",
    breathe_block_interval: Annotated[str, typer.Option(help="breath block interval of Parlia")] = "1 days",
    max_elected_validators: Annotated[str, typer.Option(help="maxElectedValidators of StakeHub")] = "45",
    unbond_period: Annotated[str, typer.Option(help="unbondPeriod of StakeHub")] = "7 days",
    downtime_jail_time: Annotated[str, typer.Option(help="downtimeJailTime of StakeHub")] = "2 days",
    felony_jail_time: Annotated[str, typer.Option(help="felonyJailTime of StakeHub")] = "30 days",
    init_felony_slash_scope: str = "28800",
    misdemeanor_threshold: str = "50",
    felony_threshold: str = "150",
    init_voting_delay: Annotated[str,
                                 typer.Option(help="INIT_VOTING_DELAY of BSCGovernor")] = "0 hours / BLOCK_INTERVAL",
    init_voting_period: Annotated[str,
                                  typer.Option(help="INIT_VOTING_PERIOD of BSCGovernor")] = "7 days / BLOCK_INTERVAL",
    init_proposal_threshold: Annotated[str, typer.Option(help="INIT_PROPOSAL_THRESHOLD of BSCGovernor")] = "200 ether",
    init_quorum_numerator: Annotated[str, typer.Option(help="INIT_QUORUM_NUMERATOR of BSCGovernor")] = "10",
    propose_start_threshold: Annotated[
        str, typer.Option(help="PROPOSE_START_GOVBNB_SUPPLY_THRESHOLD of BSCGovernor")] = "10_000_000 ether",
    init_min_period_after_quorum: Annotated[
        str, typer.Option(help="INIT_MIN_PERIOD_AFTER_QUORUM of BSCGovernor")] = "uint64(1 days / BLOCK_INTERVAL)",
    init_minimal_delay: Annotated[str, typer.Option(help="INIT_MINIMAL_DELAY of BSCTimelock")] = "24 hours",
    lock_period_for_token_recover: Annotated[str,
                                             typer.Option(help="LOCK_PERIOD_FOR_TOKEN_RECOVER of TokenHub")] = "7 days",
):
    global network, chain_id, hex_chain_id
    network = "dev"
    chain_id = dev_chain_id
    hex_chain_id = convert_chain_id(chain_id)

    try:
        result = subprocess.run(
            [
                "node", "-e",
                "const exportsObj = require(\'./scripts/validators.js\'); console.log(exportsObj.validatorSetBytes.toString(\'hex\'));"
            ],
            capture_output=True,
            text=True,
            check=True,
            cwd=work_dir
        )
        init_validator_set_bytes = result.stdout.strip()[2:]
    except subprocess.CalledProcessError as e:
        raise Exception(f"Error getting init_validatorset_bytes: {e}")

    generate_system()
    generate_cross_chain()
    generate_system_reward()
    generate_gov_hub()
    generate_slash_indicator(misdemeanor_threshold, felony_threshold, init_felony_slash_scope)
    generate_relayer_hub(whitelist_1, whitelist_2)
    generate_tendermint_light_client(init_consensus_bytes)
    generate_validator_set(init_validator_set_bytes, init_burn_ratio, epoch)
    generate_token_recover_portal(source_chain_id, token_recover_portal_protector)
    generate_stake_hub(
        breathe_block_interval, init_bc_consensus_addresses, init_bc_vote_addresses, max_elected_validators,
        unbond_period, downtime_jail_time, felony_jail_time, stake_hub_protector
    )
    generate_governor(
        block_interval, init_voting_delay, init_voting_period, init_proposal_threshold, init_quorum_numerator,
        propose_start_threshold, init_min_period_after_quorum, governor_protector
    )
    generate_timelock(init_minimal_delay)
    generate_token_hub(lock_period_for_token_recover)

    generate_genesis()
    print("Generate genesis of dev environment successfully")


@main.command(help="Recover from the backup")
def recover():
    contracts_dir = os.path.join(work_dir, "contracts")
    for file in os.listdir(contracts_dir):
        if file.endswith(".bak"):
            c_file = file[:-4] + ".sol"
            shutil.copyfile(os.path.join(contracts_dir, file), os.path.join(contracts_dir, c_file))
            os.remove(os.path.join(contracts_dir, file))

    contracts_dir = os.path.join(contracts_dir, "BC_fusion")
    for file in os.listdir(contracts_dir):
        if file.endswith(".bak"):
            c_file = file[:-4] + ".sol"
            shutil.copyfile(os.path.join(contracts_dir, file), os.path.join(contracts_dir, c_file))
            os.remove(os.path.join(contracts_dir, file))

    print("Recover from the backup successfully")


@main.command(help="Generate init holders")
def generate_init_holders(
    init_holders: Annotated[str, typer.Argument(help="A list of addresses separated by comma")],
    template_file: str = "./scripts/init_holders.template",
    output_file: str = "./scripts/init_holders.js"
):
    init_holders = init_holders.split(",")
    data = {
        "initHolders": init_holders,
    }

    generate_from_template(data, template_file, output_file)
    print("Generate init holders successfully")


@main.command(help="Generate validators")
def generate_validators(
    file_path: str = "./validators.conf",
    template_file: str = "./scripts/validators.template",
    output_file: str = "./scripts/validators.js"
):
    file_path = os.path.join(work_dir, file_path)
    validators = []

    with open(file_path, "r") as file:
        for line in file:
            vs = line.strip().split(",")
            if len(vs) != 5:
                raise Exception(f"Invalid validator info: {line}")
            validators.append(
                {
                    "consensusAddr": vs[0],
                    "feeAddr": vs[1],
                    "bscFeeAddr": vs[2],
                    "votingPower": vs[3],
                    "bLSPublicKey": vs[4],
                }
            )

    data = {
        "validators": validators,
    }

    generate_from_template(data, template_file, output_file)
    print("Generate validators successfully")


@main.command(help="Generate errors signature")
def generate_error_sig(dir_path: str = "./contracts/BC_fusion"):
    dir_path = os.path.join(work_dir, dir_path)

    annotation_prefix = "    // @notice signature: "
    error_pattern = re.compile(r"^\s{4}(error)\s([a-zA-Z]*\(.*\));\s$")
    annotation_pattern = re.compile(r"^\s{4}(//\s@notice\ssignature:)\s.*\s$")
    for file in os.listdir(dir_path):
        if file.endswith(".sol"):
            file_path = os.path.join(dir_path, file)
            with open(file_path) as f:
                content = f.readlines()
            for i, line in enumerate(content):
                if error_pattern.match(line):
                    error_msg = line[10:-2]
                    # remove variable names
                    match = re.search(r"\((.*?)\)", error_msg)
                    if match and match.group(1) != "":
                        variables = [v.split()[0].strip() for v in match.group(1).split(",")]
                        error_msg = re.sub(r"\((.*?)\)", f"({','.join(variables)})", error_msg)
                    sig = Web3.keccak(text=error_msg)[:4].hex()
                    annotation = annotation_prefix + sig + "\n"
                    # update/insert annotation
                    if annotation_pattern.match(content[i - 1]):
                        content[i - 1] = annotation
                    else:
                        content.insert(i, annotation)
            with open(file_path, "w") as f:
                f.writelines(content)


if __name__ == "__main__":
    main()
