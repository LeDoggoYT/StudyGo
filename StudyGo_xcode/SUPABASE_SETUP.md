# StudyGo / Supabase – Stand 12. Dezember 2026

Die App ist mit `https://yltucmmbjnrzostptqbl.supabase.co` verbunden. In `StudyGo/Auth/SupabaseConfig.swift` steht ausschliesslich der aktive öffentliche `sb_publishable_…`-Key. Secret-, service_role-, Google- und SMTP-Zugangsdaten gehören nicht in die App.

## Erledigt und geprüft

- Supabase-MCP-Zugriff funktioniert. Vor der Einrichtung waren `public` und die Nutzerverwaltung leer. Eine laufende Vorlagen-Ladung wurde in den aktiven Prozessen nicht gefunden; Projektdateien und vorhandene Assets wurden vor Änderungen geprüft.
- Keine `AGENTS.md` in den Projekt- oder übergeordneten Verzeichnissen gefunden. Die bisherigen Einrichtungshinweise wurden gelesen.
- Vollständige Projektsicherung: `/Users/tiago/Documents/StudyGo-Backups/before-supabase-20261212`.
- Tabelle `public.learner_profiles` für Nutzer-ID, Name, Lerntage, Minuten, Fächer und Onboarding-Status angelegt. Migration: `supabase/migrations/20261211234636_create_learner_profiles_with_owner_rls.sql`.
- RLS erlaubt angemeldeten Nutzern SELECT, INSERT, UPDATE und DELETE ausschliesslich mit ihrer eigenen `auth.uid()`. UPDATE prüft sowohl bisherigen als auch neuen Besitzer. Unangemeldete Clients haben keine Tabellenrechte.
- Der RLS-Verhaltenstest in `Tests/learner_profiles_rls.sql` lief direkt auf Supabase erfolgreich: eigene CRUD-Operationen, Sperre fremder Daten, Sperre einer Besitzeränderung und anonymer Zugriffe. Sämtliche Testnutzer und Testprofile wurden mit ROLLBACK entfernt. Danach weiterhin 0 Auth-Nutzer und 0 Profile.
- Supabase-Prüfung nach der Migration: keine gemeldeten Sicherheits-, Performance- oder Gesundheitsprobleme; alle drei Prüfbereiche vollständig.
- Lernprofil wird nach Anmeldung und beim Aktivieren der App geladen. Änderungen werden zuerst lokal gespeichert und anschliessend hochgeladen. Fehlgeschlagene Uploads bleiben pro Nutzer als ausstehend markiert und werden beim nächsten Aktivieren erneut versucht. Ein vorhandenes lokales Kontoprofil wird hochgeladen, wenn serverseitig noch keines existiert. Ein Gastprofil wird keinem Konto automatisch zugeordnet.
- Der lokale Modus bleibt auch bei konfiguriertem Supabase verfügbar. Bestehende SwiftData-Dateien und Lerninhalte bleiben erhalten. Decks, Karten, Kartenposition, letzter Lernzeitpunkt, Lerntage und einzelne Lernantworten werden ebenfalls im Supabase-Konto gespeichert; SwiftData dient als lokale Anzeigekopie. Siehe den Abschnitt zur Kontospeicherung weiter unten.
- Bei parallelen Änderungen auf mehreren Geräten gilt für das gesamte Lernprofil der zuletzt erfolgreich hochgeladene Stand. Eine feldweise Konfliktauflösung ist nicht implementiert.
- E-Mail-Anmeldung: Eingabevalidierung, OTP-Anforderung und Verifizierung, Sitzungsspeicherung im Schlüsselbund, gemeinsames Token-Refresh für gleichzeitige Aufrufe und Abmeldung sind implementiert. Tests verwenden einen separaten Speichersimulator und greifen nicht auf den persönlichen Schlüsselbund zu.
- Google: vorhandener ASWebAuthenticationSession-Ablauf mit PKCE/S256 geprüft. Der Providerstatus wird vor dem Browserstart abgefragt. Rückleitungen müssen exakt `studygo://auth/callback` entsprechen und einen nichtleeren Autorisierungscode enthalten. Das URL-Schema ist auch in der gebauten App registriert. Der aktive Browserdialog verarbeitet den Callback und tauscht den Code mit dem nur für diesen Ablauf erzeugten Verifier aus.
- macOS-Debug-Build und iOS-Simulator-Debug-Build erfolgreich. Keine Simulator-Runtime installiert, daher kein iPhone-Laufzeittest. Keine weitere Computeroberflächen- oder Schlüsselbundfreigabe angefordert.
- Live-HTTP-Prüfung: `/auth/v1/health` und `/auth/v1/settings` liefern HTTP 200. Unangemeldeter Profilzugriff wird mit HTTP 401 / SQLSTATE 42501 abgewiesen. Ein absichtlich ungültiger OTP wird mit HTTP 403 / `otp_expired` abgewiesen. Dabei wurde keine E-Mail verschickt oder ein Nutzer angelegt.

## Kontospeicherung für Decks und Fortschritt

Zusätzlich eingerichtet: `public.study_decks` (inklusive Karten als JSON und Fortsetzungsposition), `public.study_days` und `public.study_answers` (Karten-ID, richtig/falsch, Lern-/Testmodus und Zeitpunkt). Alle Tabellen verwenden RLS und zusammengesetzte Besitzer-Schlüssel. Fremde Konten und unangemeldete Clients haben keinen Zugriff. Die Funktionen `save_study_deck` und `record_study_answer` laufen mit den Rechten des angemeldeten Nutzers, ohne SECURITY DEFINER. Eine Lernantwort, der Fortschritt und der Lerntag werden atomar gespeichert. Eine stabile Antwort-ID verhindert doppelte Zählung bei wiederholten Requests.

Für angemeldete Nutzer ist Supabase der Hauptspeicher. Decks erstellen, bearbeiten, löschen und Fortschritt speichern benötigen eine Verbindung und werden erst nach Serverbestätigung lokal übernommen. Bei fehlender Verbindung wird keine erfolgreiche Speicherung vorgetäuscht. Die letzte lokale Kopie bleibt lesbar. Laden erfolgt beim Öffnen des Kontobereichs, bei App-Aktivierung und über „Kontodaten aktualisieren“ im Profil. Es gibt keine Live-Übertragung per Realtime; bei parallelen Inhaltsänderungen desselben Decks gilt die zuletzt gespeicherte Bearbeitung. Inhaltsbearbeitung erhält den serverseitigen Lernfortschritt; gleichzeitige Lernantworten werden durch eine Zeilensperre serialisiert.

Vorhandene lokale Kontodaten erhalten einmalig stabile IDs und werden idempotent übernommen. Bereits synchronisierte Cache-Daten werden niemals erneut als Altdaten hochgeladen; ein auf einem anderen Gerät gelöschtes Deck erscheint deshalb nicht wieder. Alle Seiten der Serverdaten werden vollständig geladen, bevor die lokale Kopie ersetzt wird. Die SwiftData-Erweiterung wurde mit einer echten alten Test-Speicherdatei geprüft; Decks, Karten und Lerntage blieben erhalten.

Gastdaten bleiben ohne Konto lokal. Im Profil eines angemeldeten Kontos gibt es „Gastdaten in dieses Konto übernehmen“. Nach Bestätigung werden vorhandene Gast-Decks und Lerntage kopiert; die Originale bleiben erhalten. Wiederholte Übernahme erzeugt keine Duplikate und überschreibt keine inzwischen im Konto bearbeiteten Decks. Frühere einzelne Antworten können nicht rückwirkend rekonstruiert werden, weil die alte App nur Position, letzten Lernzeitpunkt und Lerntage gespeichert hat.

Die Migration `supabase/migrations/20261212000004_account_study_content.sql` wurde auf Supabase angewendet. `Tests/study_content_rls.sql` prüft Kontotrennung, RPC-Zugriffsschutz, atomaren Fortschritt, Erhalt des Fortschritts bei Inhaltsbearbeitung und Wiederholbarkeit von Lernantworten direkt in einer zurückgerollten Testtransaktion.

Lokale Prüfung mit isolierten Testdaten, simulierten HTTP-Antworten und zwei getrennten Gerätespeichern:

```sh
zsh Tests/run_content_checks.sh
```

Geprüft werden alte SwiftData-Datei, Altdatenübernahme ohne Duplikate, Wiederherstellung auf einem leeren zweiten Speicher, Abbruch eines mehrseitigen Downloads ohne Datenverlust, Offline-Fehler beim Speichern/Löschen, Cloud-Bearbeitung/Fortschritt und das Übernehmen von serverseitigen Löschungen. Ein echter Gerätewechsel mit Supabase-Anmeldung bleibt vom Abschluss der nachstehenden Auth-Einrichtung abhängig.

## Noch offen: Auth-Konfiguration des Projekts

Die öffentliche Auth-Schnittstelle bestätigt: E-Mail aktiv, Registrierungen erlaubt, E-Mail-Bestätigung erforderlich, Google deaktiviert.

Der vorhandene Supabase-OAuth-Token darf Datenbank/MCP verwenden, aber die Management-API verweigert das Lesen der Auth-Konfiguration:

```
HTTP 403: OAuth token missing required scopes (auth_config_read)
GET /v1/projects/yltucmmbjnrzostptqbl/config/auth
```

Deshalb wurden E-Mail-Vorlagen, Code-Ablaufzeit, SMTP und Redirect-Allowlist **nicht als eingerichtet oder geprüft ausgegeben**. Es gab keine weiteren Versuche, Computerzugriff zu erhalten. Für die restlichen Einstellungen gibt es zwei Wege:

1. Im Supabase-Dashboard die folgenden Einstellungen selbst setzen; oder
2. Einen auf dieses Projekt beschränkten Management-Token mit Leserechten und Schreibrechten für die Auth-Konfiguration über `SUPABASE_ACCESS_TOKEN` bereitstellen. Keine Datenbank- oder service_role-Schlüssel verwenden. Das vorbereitete Script kann danach direkt ausgeführt werden:

```sh
python3 Scripts/configure_supabase_auth.py          # Vorschau
python3 Scripts/configure_supabase_auth.py --apply  # Anwenden + zurücklesen
```

Das Script speichert keine Zugangsdaten. Es ergänzt bestehende Redirects und E-Mail-Vorlagen, erhält die Site-URL und andere Provider und aktiviert Google nur bei ausdrücklich bereitgestellter Google-Konfiguration.

### E-Mail-Code

In [Authentication / Email Templates](https://supabase.com/dashboard/project/yltucmmbjnrzostptqbl/auth/templates) müssen **Magic Link** und **Confirm signup** einen sichtbaren Code mit `{{ .Token }}` enthalten, z. B.:

```html
<h2>Dein StudyGo-Anmeldecode</h2>
<p>{{ .Token }}</p>
<p>Gib diesen Code in StudyGo ein. Teile ihn mit niemandem.</p>
```

Empfohlene und im Script vorbereitete Einstellungen: 6 Ziffern, 600 Sekunden Gültigkeit. Die App akzeptiert 6–10 ASCII-Ziffern, fordert bei erneutem Versand 60 Sekunden Wartezeit und verifiziert mit `type: email`. E-Mail-Bestätigung bleibt eingeschaltet. Die serverseitigen Versandlimits bleiben erhalten.

Ein echter Codeversand und eine Anmeldung mit zugestelltem Code sind noch nicht Ende-zu-Ende getestet. Dafür wird eine verwendbare Test-E-Mail-Adresse benötigt. Der Supabase-Standardversand ist auf freigegebene Teamadressen beschränkt; für allgemeine Nutzer ist ein eigener SMTP-Dienst erforderlich. Ob bereits SMTP eingerichtet ist, konnte wegen der fehlenden Auth-Leserechte nicht festgestellt werden.

Für SMTP benötigt werden: **Host, Port, Benutzername, Passwort/API-Key, verifizierte Absenderadresse und Absendername**. Optionaler Script-Input: `STUDYGO_SMTP_HOST`, `STUDYGO_SMTP_PORT`, `STUDYGO_SMTP_USER`, `STUDYGO_SMTP_PASSWORD`, `STUDYGO_SMTP_SENDER_EMAIL`, `STUDYGO_SMTP_SENDER_NAME`.

### Google und Callback

In [Authentication / Providers](https://supabase.com/dashboard/project/yltucmmbjnrzostptqbl/auth/providers) ist Google derzeit deaktiviert. Benötigt werden eine **Google-OAuth-Client-ID vom Typ Web application** und das zugehörige **Client-Secret**. Ob deaktiviert gespeicherte Zugangsdaten existieren, ist mit der vorhandenen Berechtigung nicht lesbar. Das Secret ausschliesslich in Supabase hinterlegen.

Im Google-Cloud-OAuth-Client muss folgende autorisierte Redirect-URI stehen:

```
https://yltucmmbjnrzostptqbl.supabase.co/auth/v1/callback
```

Bei einer Google-App im Testmodus muss die E-Mail-Adresse des Testkontos als Testnutzer freigegeben sein.

In [Supabase / URL Configuration](https://supabase.com/dashboard/project/yltucmmbjnrzostptqbl/auth/url-configuration) zusätzlich folgenden App-Redirect erlauben; bestehende Redirects erhalten:

```
studygo://auth/callback
```

Optionaler Script-Input: `STUDYGO_GOOGLE_CLIENT_ID` und `STUDYGO_GOOGLE_CLIENT_SECRET`. Erst danach kann ein echter Google-Browserablauf einschliesslich Rückleitung Ende-zu-Ende geprüft werden.

## Online-Erkennung im Scan

Die Edge Function `scan-text` nimmt Fotos von angemeldeten StudyGo-Konten entgegen und gibt den bei OCR.space erkannten Text zurück. StudyGo zeigt das Ergebnis als Vorschau. Im Gastmodus und bei fehlender Serverkonfiguration oder Verbindung übernimmt Apple Vision die Erkennung direkt auf dem Gerät.

Der Projektbetreiber hinterlegt einmalig `OCR_SPACE_API_KEY` in [Supabase Edge Function Secrets](https://supabase.com/dashboard/project/yltucmmbjnrzostptqbl/functions/secrets). Dafür eignet sich ein [kostenloser Projekt-Key von OCR.space](https://ocr.space/ocrapi/freekey). Die Edge Function prüft die StudyGo-Sitzung. Der OCR-Key bleibt auf dem Server, und die App sendet ein Foto erst, wenn die Funktion ihre Bereitschaft bestätigt. Beim Deploy bleibt `verify_jwt` aktiviert.

## Lokale Prüfungen wiederholen

Im Projektordner:

```sh
swiftc -parse-as-library StudyGo/Auth/SupabaseConfig.swift StudyGo/Auth/AccountStore.swift Tests/AccountStoreChecks.swift -o /tmp/studygo-account-checks
/tmp/studygo-account-checks
swiftc -parse-as-library StudyGo/Auth/SupabaseConfig.swift StudyGo/Auth/AccountStore.swift Tests/SupabaseAccountChecks.swift -o /tmp/studygo-supabase-checks
/tmp/studygo-supabase-checks
```

Die Supabase-Accountchecks verwenden simulierte HTTP-Antworten: OTP-Payloads, Sitzungsannahme, Profildownload, Offline-Upload mit Wiederaufnahme, Refresh-Zusammenfassung, Offline-Abmeldung, Trennung zweier Konten, Callback-Prüfung und deaktivierter Google-Provider. Dies ersetzt keinen echten Codeversand oder Google-Login.

```sh
xcodebuild -project StudyGo.xcodeproj -scheme StudyGo -configuration Debug -destination 'platform=macOS' -derivedDataPath /tmp/StudyGo-Supabase-Build CODE_SIGNING_ALLOWED=NO build
xcodebuild -project StudyGo.xcodeproj -scheme StudyGo -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath /tmp/StudyGo-Supabase-iOS CODE_SIGNING_ALLOWED=NO build
```

Die Builds wurden ohne Codesignierung erstellt. Distribution und physische iPhone-Installation wurden nicht geprüft.

## Referenzen

- [Supabase E-Mail-OTP](https://supabase.com/docs/guides/auth/auth-email-passwordless)
- [Supabase SMTP und Versandbeschränkungen](https://supabase.com/docs/guides/auth/auth-smtp)
- [Supabase Google-Anmeldung](https://supabase.com/docs/guides/auth/social-login/auth-google)
- [Supabase Auth-Konfiguration per API](https://supabase.com/docs/reference/api/v1-update-auth-service-config)
- [Supabase Row Level Security](https://supabase.com/docs/guides/database/postgres/row-level-security)
