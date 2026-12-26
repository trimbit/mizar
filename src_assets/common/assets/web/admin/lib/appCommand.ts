import type { StreamApp } from './api';

/**
 * Command that opens an application the way the Finder does. An application that is already open
 * comes to the front instead of starting twice. Null when the path cannot be put into a command.
 */
export function openCommand(appPath: string): string | null {
  return /["\\$\r\n]/.test(appPath) ? null : `/usr/bin/open "${appPath}"`;
}

/** Whether this is a command from openCommand() */
export const isOpenCommand = (cmd: string) => /^\/usr\/bin\/open "[^"]+\.app"$/i.test(cmd);

/** Whether an entry of the app list starts this application, opened or by its executable. */
export function opensApp(entry: StreamApp, appPath: string): boolean {
  return [entry.cmd, ...(entry.detached ?? [])].some((cmd) => {
    const after = cmd?.split(appPath)[1];
    return after !== undefined && /^(["'/\s]|$)/.test(after);
  });
}
