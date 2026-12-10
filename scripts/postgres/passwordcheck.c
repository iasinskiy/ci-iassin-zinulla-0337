#include "postgres.h"

#include "commands/user.h"
#include "fmgr.h"
#include "mb/pg_wchar.h"

PG_MODULE_MAGIC;

static check_password_hook_type previous_hook = NULL;

/* PostgreSQL 16's stock passwordcheck length is compiled in as eight. */
static void
check_password(const char *role, const char *password, PasswordType type,
               Datum valid_until, bool valid_until_is_null)
{
    if (previous_hook)
        previous_hook(role, password, type, valid_until, valid_until_is_null);

    if (type != PASSWORD_TYPE_PLAINTEXT)
        ereport(ERROR,
                (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                 errmsg("submit a plaintext password so its length can be checked")));

    if (pg_mbstrlen(password) < 12)
        ereport(ERROR,
                (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
                 errmsg("password must be at least 12 characters long")));
}

void
_PG_init(void)
{
    previous_hook = check_password_hook;
    check_password_hook = check_password;
}
