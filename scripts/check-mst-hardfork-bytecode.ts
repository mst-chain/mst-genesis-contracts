import 'dotenv/config';
import {execFileSync} from 'child_process';
import * as fs from "fs";
import * as fsp from 'fs/promises';
import * as os from "node:os";
import * as path from "node:path";

const log = console.log;

let contractNameMap: any = {}
const VALIDATOR_CONTRACT_ADDR = '0x0000000000000000000000000000000000001000';
contractNameMap[VALIDATOR_CONTRACT_ADDR] = 'ValidatorContract'

const SLASH_CONTRACT_ADDR = '0x0000000000000000000000000000000000001001';
contractNameMap[SLASH_CONTRACT_ADDR] = 'SlashContract'

const SYSTEM_REWARD_ADDR = '0x0000000000000000000000000000000000001002';
contractNameMap[SYSTEM_REWARD_ADDR] = 'SystemRewardContract'

const GOV_HUB_ADDR = '0x0000000000000000000000000000000000001007';
contractNameMap[GOV_HUB_ADDR] = 'GovHubContract'

const STAKE_HUB_ADDR = '0x0000000000000000000000000000000000002002';
contractNameMap[STAKE_HUB_ADDR] = 'StakeHubContract'

const STAKE_CREDIT_ADDR = '0x0000000000000000000000000000000000002003';
contractNameMap[STAKE_CREDIT_ADDR] = 'StakeCreditContract'

const GOVERNOR_ADDR = '0x0000000000000000000000000000000000002004';
contractNameMap[GOVERNOR_ADDR] = 'GovernorContract'

const GOV_TOKEN_ADDR = '0x0000000000000000000000000000000000002005';
contractNameMap[GOV_TOKEN_ADDR] = 'GovTokenContract'

const TIMELOCK_ADDR = '0x0000000000000000000000000000000000002006';
contractNameMap[TIMELOCK_ADDR] = 'TimelockContract'

// retired system addresses: all carry the same stub (contracts/Retired.sol)
for (const a of ['1003', '1004', '1005', '1006', '1008', '2000', '2001', '3000']) {
  contractNameMap['0x' + a.padStart(40, '0')] = 'Retired'
}

let hardforkName = process.env.HARDFORK
let mstUrl = process.env.MST_URL
let mstRepoDir = '/tmp/mst'

const hardforkNamePattern = /^[a-z_]+$/;
const gitRefPattern = /^[0-9A-Za-z][0-9A-Za-z._/-]{0,127}$/;

const checkHardforkBytecode = async () => {
  const mstHardforkBytecodeDir = mstRepoDir + '/core/systemcontracts/' + hardforkName
  const mainnetDir = mstHardforkBytecodeDir + '/mainnet'
  const testnetDir = mstHardforkBytecodeDir + '/coral'

  log('---------------------------------------------------------------------------')
  log(`Mainnet: compare genesis bytecode with mst repo`)
  const mainnetHardforkFiles = await searchFiles(mainnetDir)
  if (mainnetHardforkFiles.length === 0) {
    throw new Error(`cannot find any files in ${mainnetDir}`)
  }
  const mainnetGenesis = __dirname + '/../genesis.json'
  await compareGenesisWithHardforkBytecodes(mainnetGenesis, mainnetHardforkFiles)

  log('---------------------------------------------------------------------------')
  log(`Testnet: compare genesis bytecode with mst repo`)
  const testnetHardforkFiles = await searchFiles(testnetDir)
  if (testnetHardforkFiles.length === 0) {
    throw new Error(`cannot find any files in ${testnetDir}`)
  }
  const testnetGenesis = __dirname + '/../genesis-testnet.json'
  await compareGenesisWithHardforkBytecodes(testnetGenesis, testnetHardforkFiles)
};

const compareGenesisWithHardforkBytecodes = async (genesisFile: string, files: string[]) => {
  const genesis: any = require(genesisFile)
  for (const addr in genesis['alloc']) {
    if (!genesis['alloc'][addr]['code']) {
      continue;
    }

    const contractName = contractNameMap[addr]
    const bytecode = clear0x(genesis['alloc'][addr]['code'])

    log('---------------------------------------------------------------------------')
    log(contractName, addr)
    log('bytecode from genesis:', bytecode.length, )

    const bytecodeFromMst = getBytecodeFromMstRepo(contractName, files)
    if (!bytecodeFromMst) {
      log(`cannot find bytecode for ${contractName} in mst repo`)
      continue;
    }

    log('bytecode from mst repo:', bytecodeFromMst.length, )

    if (bytecode === bytecodeFromMst) {
      log('Success!')
    } else {
      throw new Error(`bytecode not match for ${contractName}`)
    }
  }
}

const getBytecodeFromMstRepo = (contractName: string, files: string[]): string | undefined => {
  for (let i = 0; i < files.length; i++) {
    const file = files[i]
    if (file.includes(`/${contractName}`)) {
      return clear0x((fs.readFileSync(file)).toString());
    }
  }
  return undefined
}

const searchFiles = async (searchDir: string, searchSuffix = ''): Promise<string[]> => {
  let fileList: string[] = []
  try {
    const files = await fsp.readdir(searchDir);

    for (const file of files) {
      const filePath = path.join(searchDir, file);
      const stats = await fsp.stat(filePath);

      // recursive search
      if (stats.isDirectory()) {
        fileList = fileList.concat(await searchFiles(filePath));
      } else {
        if (searchSuffix.length > 0 && filePath.endsWith(searchSuffix)) {
          // success find target file which ends with searchSuffix
          fileList.push(filePath)
        }
      }
    }
  } catch (err) {
    console.error(`!! Error reading directory ${searchDir}:`, err);
  }

  return fileList;
}

const clear0x = (str: string) => {
  if (str.startsWith('0x')) return str.substring(2)
  return str
};

const normalizeHardforkName = (name: string) => {
  const normalized = name.trim().toLowerCase();
  if (!hardforkNamePattern.test(normalized)) {
    throw new Error(`invalid HARDFORK: ${name}`);
  }
  return normalized;
};

const extractCommitId = (input: string) => {
  const trimmed = input.trim();
  let commitId = trimmed;

  if (trimmed.includes('://')) {
    const parsed = new URL(trimmed);
    if (parsed.protocol !== 'https:' || parsed.hostname !== 'github.com') {
      throw new Error(`invalid MST_URL host: ${trimmed}`);
    }
    if (!parsed.pathname.startsWith('/mst-chain/mst/')) {
      throw new Error(`invalid MST_URL path: ${trimmed}`);
    }
    commitId = parsed.pathname.substring('/mst-chain/mst/'.length);
  }

  commitId = commitId.replace(/^\/+|\/+$/g, '');

  // Keep the ref syntax intentionally narrow so the workflow only accepts
  // ordinary branch/tag/commit identifiers, not shell metacharacters or git options.
  if (
    commitId.length === 0 ||
    commitId.startsWith('-') ||
    commitId.includes('..') ||
    commitId.includes('//') ||
    commitId.includes('@{') ||
    commitId.includes('\\') ||
    !gitRefPattern.test(commitId)
  ) {
    throw new Error(`invalid MST_URL ref: ${input}`);
  }

  return commitId;
};

const checkoutMstRepo = (commitId: string) => {
  const tempRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'mst-hardfork-bytecode-'));
  mstRepoDir = path.join(tempRoot, 'mst');

  try {
    execFileSync('git', ['clone', 'https://github.com/mst-chain/mst.git', 'mst'], {
      cwd: tempRoot,
      stdio: 'inherit',
    });
    execFileSync('git', ['checkout', commitId], {
      cwd: mstRepoDir,
      stdio: 'inherit',
    });
    return tempRoot;
  } catch (error) {
    fs.rmSync(tempRoot, { recursive: true, force: true });
    throw error;
  }
};

const main = async () => {

  if (!hardforkName) {
    throw new Error('HARDFORK is required in .env')
  }

  if (!mstUrl) {
    throw new Error('MST_URL is required in .env')
  }

  hardforkName = normalizeHardforkName(hardforkName)
  const commitId = extractCommitId(mstUrl)

  log('hardforkName', hardforkName, 'commitId', commitId)

  const tempRoot = checkoutMstRepo(commitId)

  try {
    await sleep(5)

    await checkHardforkBytecode();

    log('All bytecode match!')
  } finally {
    fs.rmSync(tempRoot, { recursive: true, force: true });
  }
};

const sleep = async (seconds: number) => {
  console.log('sleep', seconds, 's');
  await new Promise((resolve) => setTimeout(resolve, seconds * 1000));
};

main()
  .then(() => process.exit(0))
  .catch((error) => {
    console.error(error);
    process.exit(1);
  });
