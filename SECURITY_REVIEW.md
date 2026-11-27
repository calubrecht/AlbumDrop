# AlbumDrop Security Review & Remediation Plan

This document contains the findings from the general security audit of the AlbumDrop PHP/JS application, along with a prioritized remediation task list.

---

## 1. Executive Summary & Findings Matrix

| Priority | Area | Issue Description | Primary Location |
| :--- | :--- | :--- | :--- |
| **P0 - Critical** | File Handling | Uploaded files retain user extensions and store directly in webroot; MIME validation relies only on prefix check. | `src/include/imageInfo.php` |
| **P0 - Critical** | Output Encoding | Dynamic user inputs (error URIs, image names, user display names) rendered without HTML entity encoding. | `src/403.php`, `src/404.php`, `src/templates/imgFuncs.php`, `src/templates/gallery.php` |
| **P1 - High** | Cryptography | Non-cryptographic pseudo-random number generator (`rand()`) used for password recovery tokens and identifiers. | `src/include/funcs.php`, `src/include/user.php` |
| **P1 - High** | Request Integrity | CSRF verification is missing on key JSON endpoints (registration, password reset, logout) and uses an unauthenticated double-submit cookie. | `src/include/albumdrop.php`, `src/include/funcs.php` |
| **P2 - Medium** | Session Management | Session cookies lack `HttpOnly`, `Secure`, and `SameSite` flags; session expiration defaults to 30 days without idle timeout. | `src/include/albumdrop.php`, `src/include/user.php` |
| **P2 - Medium** | Resource Limits | Image dimensions are not verified before loading with GD, creating susceptibility to memory exhaustion from oversized dimensions. | `src/include/imageInfo.php` |
| **P2 - Medium** | Information Exposure | Internal database errors (`$db->error`) returned in HTTP 500 responses; schema and test scripts located in project directories. | `src/include/db.php`, `src/include/test.php`, `albumDrop.sql` |
| **P3 - Low** | Code Stability | PHP syntax bugs (arithmetic addition on arrays, JS exception syntax in PHP catch blocks, assignment inside conditional). | `src/include/albumdrop.php`, `src/include/db.php`, `src/include/user.php` |

---

## 2. In-Depth Technical Findings & Recommendations

### 2.1 File Upload Architecture
- **Issue**: `uploadImage()` in `src/include/imageInfo.php` cleans filenames via `scrubName()`, but retains original file extensions and places files in `data/images/` under the web-accessible tree. MIME checking uses `mime_content_type()` with only a substring check (`image/`). While `.htaccess` includes redirection rules, non-Apache environments (Nginx, Caddy) or setups without `AllowOverride` leave the storage directory directly reachable. Additionally, SVG image formats can contain executable markup if rendered directly by browsers.
- **Remediation**:
  1. Relocate uploaded image storage outside the document root (e.g., `../storage/images/` and `../storage/thumbs/`).
  2. Generate random filenames using UUIDv4 or `random_bytes()` rather than user-supplied filenames.
  3. Validate extensions against a strict whitelist (`.jpg`, `.jpeg`, `.png`, `.webp`, `.gif`).
  4. Serve files through an application gateway script with `Content-Disposition: attachment` or sanitize SVG uploads.
  5. Re-encode raster images using GD or ImageMagick during ingestion to strip embedded metadata.

### 2.2 Output Sanitization & Context-Aware Encoding
- **Issue**:
  - `src/403.php` and `src/404.php` print `$_SERVER['REQUEST_URI']` unencoded into HTML.
  - `src/templates/imgFuncs.php` constructs HTML strings using `$fileName` and `$owner` without sanitization. In `src/js/album.js`, this HTML is assigned directly to `.innerHTML`.
  - `src/templates/gallery.php` renders `$user` directly into the heading.
- **Remediation**:
  1. Apply `htmlspecialchars($var, ENT_QUOTES | ENT_HTML5, 'UTF-8')` to all dynamic values printed in PHP templates.
  2. In frontend JavaScript, utilize `textContent` or `innerText` instead of `innerHTML` when setting filenames and usernames.
  3. Deploy a Content Security Policy (CSP) header prohibiting inline script execution.

### 2.3 Cryptographic Token Generation
- **Issue**: `makeID()` in `src/include/funcs.php` relies on `rand()`, a predictable pseudo-random number generator. Password recovery tokens in `src/include/user.php` are generated using `makeID(25, 0)`, leaving tokens susceptible to prediction.
- **Remediation**:
  1. Replace `rand()` with `random_bytes()` or `random_int()`.
  2. Implement `bin2hex(random_bytes(32))` for authentication, CSRF, and password reset tokens.
  3. Store hashed versions (SHA-256) of password reset tokens in the database rather than plaintext tokens.

### 2.4 CSRF Protection & Request Integrity
- **Issue**:
  - Registration (`action=register`), password recovery initiation (`action=resetPassword`), and logout have no CSRF verification.
  - `verifyCSRF()` uses a double-submit cookie without HMAC validation or binding to the session, and relies on `apache_request_headers()`, which fails on FastCGI/Nginx environments.
- **Remediation**:
  1. Store the canonical CSRF token in the server-side `$_SESSION['csrf_token']`.
  2. Require and validate CSRF tokens across all state-changing endpoints (POST/PUT/DELETE) using `hash_equals()`.
  3. Use standard `$_SERVER['HTTP_X_XSRF_TOKEN']` to read headers portably across web servers.

### 2.5 Session Hardening
- **Issue**: Session configuration in `src/include/albumdrop.php` sets a 30-day lifetime without configuring cookie security attributes. `session_regenerate_id(true)` is omitted after password resets.
- **Remediation**:
  1. Configure `session_set_cookie_params()` before `session_start()`:
     - `httponly => true`
     - `secure => true`
     - `samesite => 'Lax'`
  2. Enable `ini_set('session.use_strict_mode', 1)`.
  3. Invoke `session_regenerate_id(true)` upon authentication changes, including password resets.

### 2.6 Image Processing Safeguards
- **Issue**: `createThumbnail()` in `src/include/imageInfo.php` creates GD image resources without preliminary dimension verification, enabling memory exhaustion from high-resolution images.
- **Remediation**:
  1. Validate image bounds via `getimagesize()` prior to calling `imagecreatefrom*()`.
  2. Reject uploads exceeding sensible dimension thresholds (e.g. max 6000x6000px).

### 2.7 Configuration & Information Disclosure
- **Issue**: Raw database error messages are displayed to users on SQL failures. `albumDrop.sql` is present in the repository root, and `src/include/test.php` contains hardcoded test credentials.
- **Remediation**:
  1. Log errors internally to secure log files and present generic user-facing messages.
  2. Remove `src/include/test.php` from production code.
  3. Exclude database migration scripts and sensitive configuration from public paths.

### 2.8 Code Quality Fixes
- `src/include/albumdrop.php` (line 112): Fix assignment in comparison (`$err = 2` -> `$err === 2`).
- `src/include/db.php` (lines 26, 35, 55, 66): Fix string concatenation operator (`+` -> `.`) and properly format `$this->db->errorInfo()` array.
- `src/include/user.php` (lines 85, 177): Replace JS syntax `e.getMessage()` with valid PHP `$e->getMessage()`.
- `albumDrop.sql` & `src/include/db.php`: Set character set to `utf8mb4` instead of `latin1`.

---

## 3. Prioritized Remediation Task List

### Phase 1: High Priority / Critical Fixes
- [ ] **Upload Path & Storage Isolation**:
  - [ ] Move upload target directory outside public document root.
  - [ ] Generate unique random storage filenames (`bin2hex(random_bytes(16))`).
  - [ ] Restrict permitted upload extensions to standard raster formats (`.jpg`, `.jpeg`, `.png`, `.webp`, `.gif`).
- [ ] **Context-Aware Output Encoding**:
  - [ ] Escape `$_SERVER['REQUEST_URI']` in `src/403.php` and `src/404.php`.
  - [ ] Escape `$user` in `src/templates/gallery.php`.
  - [ ] Escape `$fileName` and `$owner` in `src/templates/imgFuncs.php`.
  - [ ] Update `src/js/album.js` to avoid `innerHTML` when binding user-controlled properties.
- [ ] **Cryptographic Randomness**:
  - [ ] Replace `rand()` in `makeID()` with `random_bytes()` / `random_int()`.
  - [ ] Use `bin2hex(random_bytes(32))` for password reset tokens.

### Phase 2: Integrity & Session Security
- [ ] **CSRF Defense Modernization**:
  - [ ] Implement server-side session token storage (`$_SESSION['csrf_token']`).
  - [ ] Enforce CSRF token verification on registration, password recovery, image deletion, and logout.
  - [ ] Replace `apache_request_headers()` with portable `$_SERVER` header retrieval.
- [ ] **Session Security**:
  - [ ] Add `HttpOnly`, `Secure`, and `SameSite=Lax` flags to session cookie configuration.
  - [ ] Call `session_regenerate_id(true)` during password reset flow.
  - [ ] Reduce session lifetime and implement idle expiration.

### Phase 3: Defensive Safeguards & Hardening
- [ ] **Resource Protection**:
  - [ ] Check image dimensions using `getimagesize()` before thumbnail generation.
  - [ ] Enforce max file size and resolution limits on uploads.
- [ ] **Information Exposure**:
  - [ ] Suppress database error messages in API responses.
  - [ ] Remove `src/include/test.php` and relocate `albumDrop.sql`.
- [ ] **Bug & Syntax Fixes**:
  - [ ] Fix `$err = 2` assignment bug in `src/include/albumdrop.php`.
  - [ ] Fix string concatenation with `errorInfo()` in `src/include/db.php`.
  - [ ] Fix `e.getMessage()` syntax in `src/include/user.php`.
  - [ ] Specify `charset=utf8mb4` in database connection string and table schema.
