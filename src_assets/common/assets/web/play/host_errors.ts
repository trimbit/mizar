/**
 * The host explains a refused request in English, or with a code. These are the reasons that a `/play` user can run
 * into, grouped by what the user can do about them. A reason that is not listed is shown as it is.
 */
const REASONS: Record<string, string[]> = {
  'play.host_error_unauthorized': ['Unauthorized'],
  'play.host_error_admin_only': ['Streaming session cannot access administrative endpoints'],
  'play.host_error_cross_site': [
    'Duplicate Origin header rejected',
    'Invalid Host header',
    'Cross-origin request rejected',
    'Duplicate Sec-Fetch-Site header rejected',
    'Cross-site request rejected',
  ],
  'play.host_error_bad_request': [
    'Bad Request',
    'Content type not provided',
    'Content type mismatch',
    'Invalid JSON body',
    'Invalid WebRTC offer field',
    'Missing sessionId',
    'Request body must be a JSON object',
    'Valid unsigned size is required',
    'Invalid file size',
    'uploadId and offset query parameters are required',
  ],
  'play.host_error_not_found': ['Not Found'],
  'play.host_error_too_large': ['Request body too large', 'File exceeds maximum allowed size'],
  'play.host_error_config_not_saved': ['Failed to write configuration'],
  'play.virtual_display_destroy_multiple_sessions': [
    'Cannot destroy virtual display while multiple sessions are active',
  ],
  'play.virtual_display_destroy_failed': ['Failed to destroy virtual display'],
  'play.host_error_display_busy': ['Another display operation is in progress'],

  // Files
  'play.host_error_files_disabled': ['file_transfer_disabled'],
  'play.host_error_path_outside': ['Access outside allowed root is forbidden'],
  'play.host_error_path_protected': [
    'Access to sensitive directory is forbidden',
    'Upload to sensitive directory is forbidden',
    'Invalid or reserved directory path segment is not allowed',
    'Reserved path segment is not allowed',
  ],
  'play.host_error_path_link': [
    'Broken symlink is not allowed',
    'Reparse point or junction is not allowed',
    'Symlink or reparse target is not allowed',
    'Symlink target is not allowed',
  ],
  'play.host_error_path_denied': ['Permission denied', 'Permission denied reading directory'],
  'play.host_error_path_missing': ['Path not found'],
  'play.host_error_path_not_folder': ['Target path is not a directory'],
  'play.host_error_path_not_file': ['Target path is not a regular file'],
  'play.host_error_path_invalid': [
    'Invalid path',
    'Invalid UTF-8 path',
    'Invalid directory path characters',
    'Invalid characters in directory path',
    'Invalid characters in resolved directory path',
    'File path is required',
    'Unable to resolve path',
    'Unable to resolve relative path',
    'Unable to resolve directory path',
    'Unable to verify canonical file path',
    'Unable to verify opened file path',
    'Unable to inspect file metadata',
  ],
  'play.host_error_file_name_invalid': ['Invalid filename'],
  'play.host_error_file_unreadable': ['Failed to open file for reading'],
  'play.host_error_file_uploading': ['Temporary staging file cannot be downloaded'],
  'play.host_error_disk_full': ['Insufficient disk space'],
  'play.host_error_uploads_busy': ['Too many concurrent uploads'],
  'play.host_error_upload_lost': [
    'Upload session expired',
    'Upload session not found',
    'Upload session is no longer active',
    'Upload session already finalized',
    'Upload is incomplete',
    'Chunk exceeds declared file size',
    'Chunk exceeds maximum allowed size',
    'Chunk offset skips unreceived bytes',
    'Invalid offset',
  ],
  'play.host_error_upload_target_gone': [
    'Upload destination is no longer valid',
    'Upload destination is not a directory',
  ],
  'play.host_error_upload_not_written': [
    'Failed to create directory',
    'Failed to create upload staging file',
    'Failed to write upload chunk',
    'Failed to flush uploaded file',
    'Failed to finalize uploaded file',
  ],

  // Streaming
  'play.host_error_stream_limit': ['Maximum concurrent WebRTC sessions reached'],
  'play.host_error_encoder_failed': ['The Mac video encoder stopped responding'],
  'play.host_error_app_gone': ['Selected application no longer exists', 'No applications found'],
  'play.host_error_no_codec': [
    'Requested AV1 codec is unavailable and browser offered no compatible fallback',
    'Requested HEVC codec is unavailable and browser did not offer H.264/AV1',
    'Browser SDP offer did not include H.264',
    'No compatible video codec (H.265/AV1/H.264) in SDP offer',
  ],
  'play.host_error_stream_failed': [
    'Missing SDP offer',
    'Invalid SDP offer',
    'SDP offer contains no video media section',
    'WebRTC PeerConnection setup failed',
    'WebRTC SDP negotiation failed',
    'Failed to generate WebRTC SDP answer',
    'WebRTC PeerConnection failed during setup',
    'WebRTC internal error',
  ],
};

export type HostReasons = ReadonlyMap<string, string>;

export function hostReasons(groups: Record<string, string[]>): HostReasons {
  return new Map(Object.entries(groups).flatMap(([key, reasons]) => reasons.map((reason) => [reason, key] as const)));
}

export const PLAY_HOST_REASONS = hostReasons(REASONS);

type Translate = (key: string, params?: Record<string, unknown>) => string;

/** Some reasons end with a detail after a colon, as in "Failed to create directory: Read-only file system". */
export function hostReasonText(reason: string, t: Translate, known: HostReasons = PLAY_HOST_REASONS): string {
  const key = known.get(reason) ?? known.get(reason.replace(/: .*$/s, ''));
  return key ? t(key) : reason;
}
