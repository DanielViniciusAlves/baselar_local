# Feature Specification: Local Baselar Study Service

**Feature Branch**: `001-local-study-service`

**Created**: 2026-12-07

**Status**: Draft

**Input**: Port the work-in-progress Baselar study app to Docker on the learner’s machine. Run the UI, database, and PDF service locally. Use the learner’s Gemini API key for embeddings and text-to-speech. Access the app without signing in.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Start Baselar on a personal computer (Priority: P1)

As a learner preparing for an exam, I can start Baselar and open it in my browser without creating an account.

**Why this priority**: Local access is the entry point for every study workflow.

**Independent Test**: Follow the startup guide on a machine with Docker and open the study workspace.

**Acceptance Scenarios**:

1. **Given** a fresh install, **When** I follow the startup guide, **Then** the workspace opens on the same machine without registration, sign-in, or hosted infrastructure setup.
2. **Given** no Gemini key is configured, **When** I open the workspace, **Then** I can see my local materials and find instructions for enabling AI features.
3. **Given** the workspace is open, **When** a second device tries to access it over the network, **Then** the connection fails.

### User Story 2 - Search exam material (Priority: P1)

As a learner, I can import a study PDF and find relevant passages by asking a question in my own words.

**Why this priority**: Finding the relevant source text makes it easier to review lengthy study documents.

**Independent Test**: Import a text-based PDF with a known passage, wait until it is ready, and locate that passage using a paraphrased query.

**Acceptance Scenarios**:

1. **Given** a valid Gemini key and a readable text-based PDF, **When** I import it, **Then** I can see its processing status and search it once it is ready.
2. **Given** a ready document, **When** I search for a known topic, **Then** I see ranked source passages with the document name and page for each passage.
3. **Given** a ready document, **When** I stop and restart the service, **Then** the document remains in my library and I can search it without reimporting it.

### User Story 3 - Listen to study material (Priority: P2)

As a learner, I can listen to pasted notes or text from a ready PDF and adjust the pace.

**Why this priority**: Listening gives learners another way to review exam material.

**Independent Test**: Generate speech for pasted notes and a PDF passage, then exercise playback controls.

**Acceptance Scenarios**:

1. **Given** a valid Gemini key and pasted notes or a selected PDF passage, **When** I request speech, **Then** I can play, pause, change playback speed, and see the text being read highlighted during playback.
2. **Given** Gemini rejects a speech request, **When** the error appears, **Then** my selected text remains available and I can retry after addressing the issue.

### Edge Cases

- Missing or invalid keys, exhausted quota, and network or Gemini outages show an actionable error. Previously saved materials remain accessible.
- Corrupt, password-protected, and image-only PDFs show an import failure with a reason. A failed import never appears ready.
- Interrupted processing resumes or appears as failed with a retry action after restart. Retrying does not duplicate searchable passages.
- An empty query prompts the learner to enter text. A query with no matching passages shows an empty state.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: Baselar MUST provide a documented Docker startup and shutdown workflow for the UI, database, and PDF processing service on one machine.
- **FR-002**: The browser workspace MUST be reachable only from the host machine by default and MUST require no application account or sign-in. The database and PDF service MUST have no externally published endpoints.
- **FR-003**: The learner MUST be able to configure and replace their own Gemini API key. Baselar MUST use it only for server-side Gemini requests and keep it out of browser responses, logs, and error messages.
- **FR-004**: During normal operation Gemini MUST be the only external service Baselar contacts. PDF extraction, passage indexing and retrieval, and study data storage MUST run locally. Gemini requests MUST contain only the text or query needed for the requested AI operation.
- **FR-005**: Learners MUST be able to import text-based PDFs and see queued, processing, ready, or failed status. Baselar MUST request embeddings for extracted passages and retain the resulting searchable index locally.
- **FR-006**: Baselar MUST support semantic search over ready PDFs using Gemini query embeddings and return ranked source passages with document names and pages.
- **FR-007**: Baselar MUST generate speech through Gemini for pasted text and selected PDF passages and provide play, pause, adjustable speed, and synchronized text highlighting.
- **FR-008**: Imported documents and searchable indexes MUST survive ordinary shutdown and restart. Learners MUST be able to browse saved materials while Gemini is unavailable.
- **FR-009**: Baselar MUST explain missing or rejected credentials, quota limits, service failures, and unreadable PDFs and offer a retry for recoverable failures.

### Key Entities

- **Study document** — An imported PDF with a name and processing status.
- **Source passage** — Extracted text tied to a document page and searchable through its embedding.
- **Speech request** — Pasted or selected text and its generated audio for playback.
- **Gemini configuration** — The learner’s credential for embedding and speech requests.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: With prerequisites installed, at least four of five first-time learners reach the study workspace within 10 minutes by following the guide, excluding initial downloads. All can open it with zero sign-in steps.
- **SC-002**: For three text-based PDFs with known passages, at least four of five predefined paraphrased queries return the expected passage in the first five results. Each returned passage identifies its document and page. The same documents remain searchable after a restart.
- **SC-003**: At least four of five first-time learners can start, pause, and change the speed of audio for both pasted notes and a PDF passage without assistance.
- **SC-004**: A smoke test from startup through import, search, and playback records zero runtime connections to external services beyond the configured AI provider. A separate device cannot open the workspace.
- **SC-005**: With access to the AI provider blocked, all previously imported documents remain visible and every attempted AI action provides an actionable error.

## Assumptions

- The first release serves one learner per machine and uses that learner’s imported PDFs as the study library.
- Managed exam catalogs, generated answers, quizzes, OCR, and migration of existing hosted accounts or data are outside this release.
- Initial setup may require downloads. AI actions require internet access and a Gemini key with access to embeddings and speech generation.
- Passage search and synchronized read-aloud come from the planned upstream product. [Baselar README](https://github.com/DanielViniciusAlves/baselar/blob/8ae93076eecc56430437cb7d08f4b72720e1999f/README.md)
