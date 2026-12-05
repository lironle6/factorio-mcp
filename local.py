#!/usr/bin/env python3
"""Local-only disposable Factorio server and companion CLI."""
import os
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parent
STATE = ROOT / 'local-test'
ENGINE = Path('/home/liron/.local/share/Steam/steamapps/common/Factorio/bin/x64/factorio')

def main():
    secret = (STATE / 'rcon-password').read_text().strip()
    env = dict(os.environ, PYTHONPATH=str(ROOT / 'src'), XDG_STATE_HOME=str(STATE / 'state'),
               FACTORIO_RCON_HOST='127.0.0.1', FACTORIO_RCON_PORT='27015',
               FACTORIO_RCON_PASSWORD=secret, FACTORIO_CHARACTER='companion')
    if sys.argv[1:] == ['client']:
        client_env = dict(os.environ, SteamAppId='427520', SteamGameId='427520')
        return subprocess.call([str(ENGINE.resolve().parent.parent / 'x64_' / 'factorio'), '--config', str(STATE / 'client-config.ini'), '--mod-directory', str(STATE / 'mods'), '--mp-connect', '127.0.0.1:34197', '--window-size', '1280x720', '--disable-audio'], env=client_env)
    if sys.argv[1:] == ['test']:
        env['FACTORIO_LOCAL_TEST'] = '1'
        return subprocess.call([str(ROOT / '.venv/bin/python'), '-m', 'pytest', 'tests/live/test_local_companion.py', '-q', '-s'], cwd=ROOT, env=env)
    if sys.argv[1:] == ['start']:
        args = [str(ENGINE), '--config', str(STATE / 'config.ini'), '--mod-directory', str(STATE / 'mods'),
                '--start-server', str(STATE / 'test.zip'), '--server-settings', str(STATE / 'server-settings.json'),
                '--bind', '127.0.0.1:34197', '--rcon-bind', '127.0.0.1:27015', '--rcon-password', secret]
        with subprocess.Popen(args, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True) as game:
            try:
                for line in game.stdout:
                    print(line.replace(secret, '<redacted>'), end='', flush=True)
            except KeyboardInterrupt:
                game.send_signal(2)
            return game.wait()
    return subprocess.call([str(ROOT / '.venv/bin/python'), '-m', 'factorio_mcp', *sys.argv[1:]], cwd=ROOT, env=env)

if __name__ == '__main__':
    raise SystemExit(main())
