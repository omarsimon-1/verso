#ifndef VERSO_FFI_H
#define VERSO_FFI_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct VersoVault VersoVault;
typedef struct VersoIpc VersoIpc;
typedef void (*VersoNoteCallback)(const char *message, void *userdata);

/* Memory management */
void verso_free_string(char *s);
void verso_free_bytes(uint8_t *buf, size_t len);

/* Paths and configuration */
char *verso_default_dir(void);
char *verso_socket_path(void);
char *verso_config_dir(void);
char *verso_config_get(const char *name);
void verso_config_set(const char *name, const char *value);

/* Vault lifecycle */
bool verso_vault_exists(const char *dir);
char *verso_vault_id(const char *dir);
VersoVault *verso_vault_create(const char *dir, const char *password, char **out_err);
VersoVault *verso_vault_open(const char *dir, const char *password, char **out_err);
void verso_vault_close(VersoVault *vault);
int32_t verso_vault_change_password(VersoVault *vault, const char *new_password, char **out_err);

/* Entries */
char *verso_vault_load_entries(VersoVault *vault, char **out_err);
int32_t verso_vault_save_entry(VersoVault *vault, const char *entry_json, char **out_err);
void verso_vault_delete_entry(VersoVault *vault, const char *id);

/* Media */
int32_t verso_media_kind(const char *path);
char *verso_vault_import_media_path(VersoVault *vault, const char *path, char **out_err);
char *verso_vault_import_media_bytes(
    VersoVault *vault,
    const char *name,
    const char *ext,
    bool video,
    const uint8_t *data,
    size_t len,
    char **out_err
);
uint8_t *verso_vault_read_media(VersoVault *vault, const char *file, size_t *out_len, char **out_err);
int32_t verso_vault_decrypt_media_to(
    VersoVault *vault,
    const char *file,
    const char *dest_path,
    char **out_err
);
void verso_vault_delete_media(VersoVault *vault, const char *file);

/* Export, backup, sync */
int64_t verso_vault_export(
    VersoVault *vault,
    const char *entries_json,
    const char *dest_dir,
    char **out_err
);
int64_t verso_backup(const char *dir, const char *dest_dir, char **out_err);
char *verso_sync_with(const char *dir, const char *host, char **out_err);

/* Markdown, search, and text helpers */
char *verso_day_markdown(const char *date_iso, const char *entries_json, char **out_err);
char *verso_markdown_parse(const char *md);
char *verso_markdown_serialize(const char *lines_json, char **out_err);
char *verso_plain_text(const char *md);
char *verso_public_text(const char *md);
char *verso_search(const char *entries_json, const char *query, size_t limit, char **out_err);

/* Agent IPC socket server */
VersoIpc *verso_ipc_start(VersoNoteCallback cb, void *userdata, char **out_err);
int32_t verso_ipc_set_state(
    VersoIpc *ipc,
    const VersoVault *vault,
    const char *entries_json,
    char **out_err
);
void verso_ipc_stop(VersoIpc *ipc);

#ifdef __cplusplus
}
#endif

#endif /* VERSO_FFI_H */
