#!/usr/bin/env python3
"""Finish Auth settings through the Management API; never stores credentials.

Requires SUPABASE_ACCESS_TOKEN with auth configuration read/write permission
for yltucmmbjnrzostptqbl. Defaults to a preview; --apply performs the update.
"""
import argparse
import json
import os
import re
import sys
import urllib.error
import urllib.request

PROJECT = "yltucmmbjnrzostptqbl"
CALLBACK = "studygo://auth/callback"
ENDPOINT = f"https://api.supabase.com/v1/projects/{PROJECT}/config/auth"
CODE_BLOCK = '<h2>Dein StudyGo-Anmeldecode</h2><p>{{ .Token }}</p><p>Gib diesen Code in StudyGo ein. Teile ihn mit niemandem.</p>'


def api(token, method="GET", body=None):
    request = urllib.request.Request(
        ENDPOINT,
        data=json.dumps(body).encode() if body is not None else None,
        method=method,
        headers={"Authorization": "Bearer " + token, "Content-Type": "application/json"},
    )
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            return json.load(response)
    except urllib.error.HTTPError as error:
        # Do not print response bodies, which might echo credential-bearing input.
        raise RuntimeError(f"Supabase HTTP {error.code}: Auth-Konfigurationsrechte des Tokens prüfen.") from None


def with_code(template):
    template = template or ""
    if re.search(r"{{\s*\.Token\s*}}", template):
        return template
    # Preserve existing branding and links while adding the numeric code.
    if re.search(r"</body>", template, re.IGNORECASE):
        return re.sub(r"</body>", lambda _: CODE_BLOCK + "</body>", template, count=1, flags=re.IGNORECASE)
    return template + CODE_BLOCK


def planned_changes(current):
    allowed = [value.strip() for value in (current.get("uri_allow_list") or "").split(",") if value.strip()]
    if CALLBACK not in allowed:
        allowed.append(CALLBACK)
    proposed = {
        "external_email_enabled": True,
        "disable_signup": False,
        "mailer_autoconfirm": False,
        "uri_allow_list": ",".join(allowed),
        "mailer_otp_exp": 600,
        "mailer_otp_length": 6,
        "mailer_templates_magic_link_content": with_code(current.get("mailer_templates_magic_link_content")),
        "mailer_templates_confirmation_content": with_code(current.get("mailer_templates_confirmation_content")),
    }
    google_id = os.environ.get("STUDYGO_GOOGLE_CLIENT_ID")
    google_secret = os.environ.get("STUDYGO_GOOGLE_CLIENT_SECRET")
    if bool(google_id) != bool(google_secret):
        raise RuntimeError("Für Google werden Client-ID UND Client-Secret benötigt.")
    if google_id:
        proposed.update(external_google_enabled=True, external_google_client_id=google_id, external_google_secret=google_secret)
    smtp_keys = {
        "STUDYGO_SMTP_HOST": "smtp_host", "STUDYGO_SMTP_PORT": "smtp_port",
        "STUDYGO_SMTP_USER": "smtp_user", "STUDYGO_SMTP_PASSWORD": "smtp_pass",
        "STUDYGO_SMTP_SENDER_EMAIL": "smtp_admin_email", "STUDYGO_SMTP_SENDER_NAME": "smtp_sender_name",
    }
    smtp = {field: os.environ.get(env) for env, field in smtp_keys.items()}
    if any(smtp.values()):
        if not all(smtp.values()):
            raise RuntimeError("SMTP benötigt Host, Port, Benutzer, Passwort, Absenderadresse und Absendername.")
        smtp["smtp_port"] = str(int(smtp["smtp_port"]))
        proposed.update(smtp)
    return {key: value for key, value in proposed.items() if current.get(key) != value}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apply", action="store_true", help="Änderungen anwenden und erneut lesen")
    args = parser.parse_args()
    token = os.environ.get("SUPABASE_ACCESS_TOKEN")
    if not token:
        parser.error("SUPABASE_ACCESS_TOKEN fehlt. Kein Secret/service_role-Key: ein Management-Token mit Auth-Konfigurationsrechten ist erforderlich.")
    current = api(token)
    changes = planned_changes(current)
    print("Geplante Änderungen:", ", ".join(sorted(changes)) or "keine")
    if not args.apply:
        print("Vorschau. Zum Anwenden --apply ergänzen.")
        return
    if changes:
        api(token, "PATCH", changes)
    verified = api(token)
    # Provider secrets can be masked in GET responses; compare all non-secret fields.
    masked = {"external_google_secret", "smtp_pass"}
    if any(verified.get(key) != value for key, value in changes.items() if key not in masked):
        raise RuntimeError("Die zurückgelesenen Einstellungen stimmen nicht mit der Änderung überein.")
    print("Auth-Konfiguration angewendet und zurückgelesen.")
    print("Google aktiv:", bool(verified.get("external_google_enabled")))
    print("Eigener SMTP-Host konfiguriert:", bool(verified.get("smtp_host")))


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, ValueError, urllib.error.URLError) as error:
        print(str(error), file=sys.stderr)
        sys.exit(1)
