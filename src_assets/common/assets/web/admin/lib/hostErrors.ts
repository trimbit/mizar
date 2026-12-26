import { hostReasons, hostReasonText as translateReason, PLAY_HOST_REASONS } from '../../play/host_errors.ts';

/** Reasons that only the console can run into. `/play` has the rest. */
const REASONS: Record<string, string[]> = {
  'hostErrors.loginThrottled': ['Too many failed login attempts. Please try again later.'],
  'hostErrors.credentialsWrong': ['Invalid username or password', 'Invalid Current Credentials'],
  'hostErrors.credentialsMissing': ['Credentials are not configured yet'],
  'hostErrors.credentialsExist': ['Credentials are already configured'],
  'hostErrors.credentialsNotSaved': ['Failed to save credentials'],
  'hostErrors.userNameEmpty': ['Invalid Username'],
  'hostErrors.passwordMismatch': ['Password Mismatch'],
  'hostErrors.browserNameInvalid': ['Invalid browser name'],
  'hostErrors.browserGone': ['Browser session not found'],
  'hostErrors.browserRequired': ['Current browser session required'],
  'hostErrors.sessionEnded': ['Session already ended'],
  'hostErrors.loginsNotSaved': ['Failed to save browser sessions'],
  'hostErrors.devicesNotSaved': ['Failed to save paired devices', 'Unable to update device profile'],
  'hostErrors.pinInvalid': ['PIN must be between 0000 and 9999'],
  'hostErrors.appsChanged': [
    'Application list changed. Reload the page and try again.',
    'Application ID changed',
    'Expected each application exactly once',
    'Invalid application order',
    'app_changed',
  ],
  'hostErrors.appsNotSaved': ['Failed to write applications', 'Unable to save application order'],
  'hostErrors.appNotStarted': ['Unable to launch application', 'launch_failed'],
  'hostErrors.busy': ['busy'],
  'hostErrors.coverUnreadable': ['Cover image not found', 'Unable to read cover image file', 'Invalid PNG cover image'],
  'hostErrors.coverSource': ['Only https://images.igdb.com is allowed'],
  'hostErrors.coverNotDownloaded': ['Failed to download cover'],
  'hostErrors.coverNotSaved': [
    'Failed to open cover file for writing',
    'Failed to write cover file',
    'Failed to save cover file',
  ],
  'hostErrors.configKeyUnknown': ['Invalid configuration key'],
  'hostErrors.configCharacters': [
    'Invalid characters in configuration value',
    'Invalid control characters in configuration value',
  ],
  'hostErrors.uploadFolderInvalid': [
    'web_file_transfer_dir must be a string',
    'Invalid web_file_transfer_dir',
    'Invalid characters in web_file_transfer_dir',
  ],
  'hostErrors.historyUnavailable': ['Session history unavailable'],
  'play.host_error_bad_request': [
    'Configuration payload must be a JSON object',
    'Invalid login payload',
    'Invalid password payload',
    'Invalid JSON payload',
    'Invalid session scope',
    'Invalid browser details',
    'Missing browser details',
    'Missing browser id',
    'Missing session id',
    'Invalid session id',
    'Invalid history settings',
    'Invalid application',
    'Invalid application selection',
    'Cover key is required',
    'Invalid cover key',
  ],
};

export const CONSOLE_HOST_REASONS = new Map([...PLAY_HOST_REASONS, ...hostReasons(REASONS)]);

/** What the host said, in the language of the console when it is a known reason. */
export function hostReasonText(
  reason: string | undefined,
  t: (key: string, params?: Record<string, unknown>) => string,
): string {
  return reason ? translateReason(reason, t, CONSOLE_HOST_REASONS) : '';
}
