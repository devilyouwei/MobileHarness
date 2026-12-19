# SQLite repositories and schema

DatabaseStorage publishes repository ports after opening the shared SQLite pool, preparing its schema and recovering interrupted work. Table owners define records, queries and writes. The root assembles these operations into transactions on the same connection.

[Assistant conversations](AssistantConversations/README.md), [messages](AssistantMessages/README.md) own Assistant history. [Agent tasks](AgentTasks/README.md) store work across roles independently of chat messages. [Writer messages and executions](WriterMessages/README.md) refer to [workspaces](WriterWorkspaces/README.md). Both roles use [communication records](AgentMessages/README.md) and [request logs](ModelRequestLog/README.md). [Listening dialogs](ListeningDialogs/README.md) record quiet-mode decisions. [Media files](MediaFiles/README.md) own the collected media index.

## Devices

[Devices](Devices/) maps stable native device identifiers to remembered device records and selection state. Reading the repository performs no Bluetooth operations.

## Shared mechanisms

[Shared](Shared/) supplies row encoding, identity and pagination utilities. Domain repositories borrow the active transaction for writes that must commit together.

<a id="工作区文件索引"></a>

## Workspace files

[WorkspaceFiles](WorkspaceFiles/) indexes the current files of a workspace. Source bytes live under StorageFiles. A write lease excludes competing writers and a workspace token guards publication. After interruption the store reconciles the index with files on disk.

## Assistant history

```mermaid
erDiagram
    assistant_conversations ||--o{ assistant_messages : owns
    assistant_messages o|--o{ assistant_messages : causes
    assistant_conversations {
        INTEGER id PK
        TEXT title
        REAL created_at
        REAL archived_at "nullable"
        INTEGER revision
    }
    agent_tasks {
        INTEGER id PK
        TEXT agent_id
        TEXT requirements_json
        TEXT status
        TEXT summary
        TEXT reason
        TEXT start_request_id "nullable"
        TEXT end_request_id "nullable"
        REAL created_at
        REAL updated_at
        REAL finished_at
    }
    assistant_messages {
        INTEGER id PK
        INTEGER conversation_id FK
        TEXT source_agent_message_id FK "nullable"
        TEXT input_key "unique per conversation"
        TEXT root_input_key
        INTEGER position
        TEXT input_kind
        INTEGER caused_by_message_id FK
        TEXT state
        TEXT user_input_json
        TEXT assistant_response_json
        TEXT skills_json
        TEXT action_catalog_json
        TEXT tool_catalog_json
        TEXT tool_calls_json
        TEXT action_results_json
        TEXT decision_json
        REAL created_at
        REAL updated_at
        REAL completed_at
        INTEGER schema_version
    }
```

## Writer history and workspace identity

```mermaid
erDiagram
    writer_workspaces o|--o{ writer_messages : owns
    writer_workspaces o|--o{ writer_request_scopes : selected
    writer_request_scopes ||--o{ writer_messages : requests
    writer_workspaces ||--o{ workspace_files : indexes
    writer_messages o|--o{ writer_messages : causes
    writer_workspaces {
        INTEGER id PK
        TEXT description
        TEXT title
        TEXT entry
        INTEGER revision
        REAL created_at
        REAL updated_at
        TEXT workspace_state
        TEXT workspace_token
        TEXT write_lease
        INTEGER has_draft
        INTEGER index_needs_recovery
        REAL deleted_at
    }
    writer_request_scopes {
        INTEGER id PK
        TEXT request_message_id FK
        INTEGER selected_workspace_id FK
        TEXT user_input_json
        TEXT run_state
        INTEGER completion_recorded
        TEXT retirement
        INTEGER request_revision
        TEXT runtime_failure_json
        TEXT runtime_results_json
        REAL created_at
        REAL updated_at
        REAL completed_at
    }
    writer_messages {
        INTEGER id PK
        INTEGER delegation_id FK
        INTEGER workspace_id FK "null for management and refused pre-task edits"
        TEXT request_message_id FK
        TEXT input_key UK
        TEXT root_input_key
        INTEGER position
        TEXT input_kind
        INTEGER caused_by_message_id FK
        TEXT state
        TEXT user_input_json
        TEXT assistant_response_json
        TEXT phase
        TEXT target_path
        TEXT tool_catalog_json
        TEXT tool_calls_json
        TEXT runtime_results_json
        REAL created_at
        REAL updated_at
        REAL completed_at
        INTEGER schema_version
    }
    workspace_files {
        INTEGER workspace_id PK,FK
        TEXT path PK
        INTEGER bytes
        TEXT fingerprint
        REAL updated_at
    }
```

## Communication and diagnostic logs

```mermaid
erDiagram
    agent_messages o|--o{ agent_messages : replies
    agent_messages o|--o{ assistant_messages : input_source
    agent_messages o|--o{ writer_messages : request_source
    agent_messages ||--o{ writer_request_scopes : request
    assistant_messages o|--o{ model_request_log : captures
    writer_messages o|--o{ model_request_log : captures
    assistant_conversations o|--o{ model_request_log : auxiliary_title
    agent_messages {
        TEXT id PK "UUID"
        TEXT sender_agent_id
        TEXT receiver_agent_id
        TEXT contract
        INTEGER schema_version
        TEXT payload_json
        TEXT correlation_id
        TEXT reply_to_id FK
        TEXT sender_context
        TEXT source_session_id
        TEXT dedupe_key "unique with sender and receiver"
        REAL created_at
        REAL received_at
        REAL consumed_at
    }
    model_request_log {
        INTEGER id PK
        INTEGER assistant_message_id FK "XOR owner"
        INTEGER writer_message_id FK "XOR owner"
        INTEGER assistant_conversation_id FK "XOR owner"
        TEXT invocation_id "unique with transport_index"
        INTEGER transport_index
        TEXT method
        TEXT url
        TEXT request_headers_json
        BLOB request_body
        INTEGER http_status
        TEXT response_headers_json
        BLOB response_body
        REAL started_at
        REAL first_byte_at
        REAL completed_at
        TEXT generation_meta_json
        TEXT capture_format
        TEXT capture_state
        TEXT capture_details_json
        REAL created_at
        REAL updated_at
        INTEGER schema_version
    }
```

<a id="编译与生命周期"></a>

## Schema and lifecycle

Startup prepares the schema and recovers interrupted work before exposing repositories. Shutdown closes admission and joins in-flight operations. Recovery marks unfinished generation and business operations interrupted and preserves committed history.

[SQLiteSchema.swift](SQLiteSchema.swift) opens version 20261220. Supported upgrades remove the media owner index and the source, session_id and input_id columns from media_files in place. The 20261219 upgrade preserves all other tables. The 20261215 through 20261217 upgrades also rebuild agent_tasks. They retain IDs and history and remove session_id. The latest updated running row per owner stays active, with largest ID breaking a tie. Earlier active rows retain their requirements and an explicit supersession reason. New rows can record opening and closing request IDs. Pre-existing tasks retain their known facts without inferred links. The 20261210 and 20261123 upgrades discard legacy task data, remove message membership and retain chat and file ownership. Database startup releases stale execution grants. AgentTask restores the current Assistant record at Actions startup. It settles interrupted Writer work separately. Unknown versions use the development reset path.

## Signal evidence tables

```mermaid
flowchart LR
    Snapshots[Invocation archive port] --> Evidence[invocation_evidence · UUID, owner, Data, time]
    Replay[Historical snapshot resolver] --> Evidence
```

Invocation owner_context is an opaque correlation string, not a business foreign key. Archives are immutable and not age-evicted; missing evidence is a real replay failure. Capacity, unknown legacy sessions and explicit protocol aliases are owned by [AgentMessages](AgentMessages/README.md#signal-evidence).
