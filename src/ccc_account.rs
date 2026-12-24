//! Password-less access between devices that are signed in to the same CCC account.
//!
//! The controlling side asks the account server for a one-time ticket (it proves who it
//! is with its login token) and sends the ticket in the password field of the login
//! request. The controlled side shows the ticket, together with the secret it received
//! when it signed in, to the account server, which answers whether both sides belong to
//! the same account. A peer that does not know tickets simply sees a wrong password.

use hbb_common::{
    config::{Config, LocalConfig},
    log,
    tokio::time::{timeout, Duration},
};
use serde_json::{json, Value};

/// Marks the password field of a login request as carrying a ticket.
const TICKET_PREFIX: &[u8] = b"ccc-ticket:";
/// Secret handed out by the account server when this device signed in.
pub const OPTION_DEVICE_SECRET: &str = "ccc-device-secret";
/// Set to "N" on a device that must always ask for its password.
pub const OPTION_ALLOW_ACCOUNT_ACCESS: &str = "ccc-allow-account-access";

const REQUEST_TIMEOUT: Duration = Duration::from_secs(4);
const VERIFY_TIMEOUT: Duration = Duration::from_secs(6);

/// Wraps a ticket for the password field of a login request.
fn encode_ticket(ticket: &str) -> Vec<u8> {
    let mut v = TICKET_PREFIX.to_vec();
    v.extend_from_slice(ticket.as_bytes());
    v
}

/// Returns the ticket carried by a password field, if it carries one.
fn decode_ticket(password: &[u8]) -> Option<&str> {
    let rest = password.strip_prefix(TICKET_PREFIX)?;
    let ticket = std::str::from_utf8(rest).ok()?;
    let valid = !ticket.is_empty()
        && ticket.len() <= 128
        && ticket
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_');
    valid.then_some(ticket)
}

/// Picks the ticket out of the account server's answer.
fn parse_ticket_response(status: u16, body: &str) -> Option<String> {
    if status != 200 {
        return None;
    }
    let v: Value = serde_json::from_str(body).ok()?;
    let ticket = v.get("ticket")?.as_str()?;
    (!ticket.is_empty()).then(|| ticket.to_owned())
}

/// Tells whether the account server confirmed the ticket.
fn parse_verify_response(status: u16, body: &str) -> bool {
    status == 200
        && serde_json::from_str::<Value>(body)
            .ok()
            .and_then(|v| v.get("ok").and_then(|ok| ok.as_bool()))
            .unwrap_or(false)
}

/// The account token as the ID server gets to see it: not at all.
///
/// Upstream hands the token of a signed-in user to its own ID server, and before that
/// waits for a key exchange with the server so the token does not travel in the clear.
/// The open-source ID server we run has no use for the token and does not do that key
/// exchange: a signed-in device would wait for it until it timed out, and no connection
/// would ever start ("Failed to secure tcp: deadline has elapsed"). The token is for the
/// account server only, which is reached over HTTPS.
pub fn rendezvous_token() -> String {
    String::new()
}

/// Controlling side: asks for a ticket to reach `peer_id`.
///
/// Returns the bytes to send as the login password, or `None` when this device is not
/// signed in, the peer is not one of the account's devices, or the server cannot be
/// reached. In all those cases the normal password flow goes on.
pub async fn request_login_ticket(peer_id: &str) -> Option<Vec<u8>> {
    let token = LocalConfig::get_option("access_token");
    if token.is_empty() {
        return None;
    }
    let api = crate::ui_interface::get_api_server();
    if api.is_empty() {
        return None;
    }
    let url = format!("{}/api/ccc/ticket", api);
    let body = json!({ "peer_id": peer_id }).to_string();
    let header = format!("Authorization: Bearer {}", token);
    let res = timeout(
        REQUEST_TIMEOUT,
        crate::post_request_with_status(url, body, &header),
    )
    .await;
    match res {
        Ok(Ok((status, body))) => parse_ticket_response(status, &body).map(|t| encode_ticket(&t)),
        Ok(Err(err)) => {
            log::warn!("Failed to request an account ticket: {}", err);
            None
        }
        Err(_) => {
            log::warn!("Timed out requesting an account ticket");
            None
        }
    }
}

/// Controlled side: checks the password field of a login request.
///
/// `None`: it is not a ticket, go on with the normal password check.
/// `Some(true)`: the peer is signed in to the same account as this device.
/// `Some(false)`: it is a ticket, but it does not open this device.
pub async fn verify_login_ticket(password: &[u8]) -> Option<bool> {
    if !password.starts_with(TICKET_PREFIX) {
        return None;
    }
    Some(match decode_ticket(password) {
        Some(ticket) => verify_ticket(ticket).await,
        None => false,
    })
}

async fn verify_ticket(ticket: &str) -> bool {
    if Config::get_option(OPTION_ALLOW_ACCOUNT_ACCESS) == "N" {
        return false;
    }
    let secret = Config::get_option(OPTION_DEVICE_SECRET);
    if secret.is_empty() {
        return false;
    }
    let api = crate::common::get_api_server(
        Config::get_option("api-server"),
        Config::get_option("custom-rendezvous-server"),
    );
    if api.is_empty() {
        return false;
    }
    let url = format!("{}/api/ccc/ticket/verify", api);
    let body = json!({
        "ticket": ticket,
        "id": Config::get_id(),
        "secret": secret,
    })
    .to_string();
    let res = timeout(
        VERIFY_TIMEOUT,
        crate::post_request_with_status(url, body, ""),
    )
    .await;
    match res {
        Ok(Ok((status, body))) => {
            let ok = parse_verify_response(status, &body);
            if !ok {
                log::info!("Account ticket rejected: {} {}", status, body);
            }
            ok
        }
        Ok(Err(err)) => {
            log::warn!("Failed to verify an account ticket: {}", err);
            false
        }
        Err(_) => {
            log::warn!("Timed out verifying an account ticket");
            false
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn id_server_never_sees_the_account_token() {
        // A non-empty token makes the client wait for a key exchange our ID server
        // does not do, which fails every connection of a signed-in device.
        assert!(rendezvous_token().is_empty());
    }
    use hbb_common::tokio;

    #[test]
    fn ticket_round_trip() {
        let wire = encode_ticket("AbC-123_xyz");
        assert_eq!(decode_ticket(&wire), Some("AbC-123_xyz"));
    }

    #[test]
    fn password_hashes_are_not_tickets() {
        // A real password field is a 32 byte SHA-256 digest.
        assert_eq!(decode_ticket(&[0x5a; 32]), None);
        assert_eq!(decode_ticket(b""), None);
        assert_eq!(decode_ticket(b"ccc-ticket"), None);
    }

    #[test]
    fn malformed_tickets_are_refused() {
        assert_eq!(decode_ticket(b"ccc-ticket:"), None);
        assert_eq!(decode_ticket(b"ccc-ticket:has space"), None);
        assert_eq!(decode_ticket(b"ccc-ticket:quote\"s"), None);
        assert_eq!(decode_ticket(b"ccc-ticket:\xff\xfe"), None);
        let long = [TICKET_PREFIX, &[b'a'; 129][..]].concat();
        assert_eq!(decode_ticket(&long), None);
    }

    #[test]
    fn ticket_response() {
        assert_eq!(
            parse_ticket_response(200, r#"{"ok":true,"ticket":"abc"}"#),
            Some("abc".to_owned())
        );
        assert_eq!(parse_ticket_response(200, r#"{"ok":true,"ticket":""}"#), None);
        assert_eq!(parse_ticket_response(200, "not json"), None);
        assert_eq!(
            parse_ticket_response(400, r#"{"error":"NOT_SAME_ACCOUNT","ticket":"abc"}"#),
            None
        );
    }

    #[test]
    fn verify_response() {
        assert!(parse_verify_response(200, r#"{"ok":true,"user":"a@example.com"}"#));
        assert!(!parse_verify_response(200, r#"{"ok":false}"#));
        assert!(!parse_verify_response(200, r#"{"ok":"true"}"#));
        assert!(!parse_verify_response(200, ""));
        assert!(!parse_verify_response(400, r#"{"ok":true}"#));
        assert!(!parse_verify_response(500, r#"{"error":"SERVER_ERROR"}"#));
    }

    #[tokio::test]
    async fn non_ticket_passwords_take_the_normal_path() {
        assert_eq!(verify_login_ticket(&[0x5a; 32]).await, None);
        assert_eq!(verify_login_ticket(b"").await, None);
        // Carries the marker but no usable ticket: refused without asking the server.
        assert_eq!(verify_login_ticket(b"ccc-ticket:bad ticket").await, Some(false));
    }
}
