// What the core says of a request that reached nothing: the board's reads (CC-14) and
// pairing's requests (CC-17) say it in the same words, which a person reads in the app's
// windows. They name the host and say why in plain words, from the code of the error the
// runtime's fetch threw: never a JavaScript error's name, such as TypeError.

/** What the network said of a request that reached nothing, in plain words, by the code of
 *  the error the runtime's fetch threw. */
const UNREACHABLE: Record<string, string> = {
  ECONNREFUSED: "it refused the connection",
  ENOTFOUND: "this Mac could not look up its address",
  EAI_AGAIN: "this Mac could not look up its address",
  ECONNRESET: "the connection was reset",
  ETIMEDOUT: "the connection timed out",
};

/**
 * A TLS failure, as Bun's fetch codes it: the handshake (EPROTO, ERR_SSL_…, ERR_TLS_…), or a
 * certificate this Mac would not trust (CERT_HAS_EXPIRED, DEPTH_ZERO_SELF_SIGNED_CERT,
 * SELF_SIGNED_CERT_IN_CHAIN, UNABLE_TO_GET_ISSUER_CERT_LOCALLY, UNABLE_TO_VERIFY_LEAF_SIGNATURE…).
 */
const TLS = /^(EPROTO|ERR_(SSL|TLS)_\w+|\w*CERT\w*|\w*SIGNATURE\w*|INVALID_CA|HOSTNAME_MISMATCH)$/;

/**
 * The sentence for a request that reached nothing: 'Could not reach <host>: it refused the
 * connection.' where the error's code says why, and 'Could not reach <host>.' where it does
 * not. `then`, when given, goes on the sentence before its full stop: ', and nothing was
 * sent again'. Never a JavaScript error's name: a person reads it, in the app's window.
 */
export function couldNotReach(host: string, error: unknown, then = ""): string {
  const code = typeof error === "object" && error !== null && "code" in error ? String(error.code) : "";
  const why = Object.hasOwn(UNREACHABLE, code) ? UNREACHABLE[code] : TLS.test(code) ? "the secure connection failed" : undefined;
  return why ? `Could not reach ${host}: ${why}${then}.` : `Could not reach ${host}${then}.`;
}
