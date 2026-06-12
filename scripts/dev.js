const { spawn } = require('child_process');
const path = require('path');
const os = require('os');

const validCommands = ['start', 'stop', 'status', 'logs'];
const command = process.argv[2] || 'start';

if (!validCommands.includes(command)) {
  console.error(`用法: npm run dev [${validCommands.join('|')}]`);
  console.error('或: npm run dev:stop / npm run dev:status / npm run dev:logs');
  process.exit(1);
}

const isWin = os.platform() === 'win32';
const scriptDir = __dirname;
let program;
let args;

if (isWin) {
  program = 'powershell';
  args = [
    '-NoProfile',
    '-ExecutionPolicy',
    'Bypass',
    '-File',
    path.join(scriptDir, 'dev.ps1'),
    command,
  ];
} else {
  program = 'bash';
  args = [path.join(scriptDir, 'dev.sh'), command];
}

const child = spawn(program, args, {
  stdio: 'inherit',
  shell: false,
});

child.on('exit', (code) => {
  process.exit(code ?? 0);
});
