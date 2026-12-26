// SPDX-License-Identifier: Apache-2.0
// Resolves the companion fsx-oxmysql-sqlite package whether checked out as:
//   - FSX_OXMYSQL_SQLITE_DIR env var
//   - ../fsx_oxmysql_sqlite (monorepo workspace layout)
//   - ../fsx-oxmysql-sqlite (sibling GitHub clone layout)

import fs from 'node:fs';
import path from 'node:path';
import { createRequire } from 'node:module';

const PKG_ROOT = path.resolve(import.meta.dirname, '..');

export function resolveOxmysqlRoot() {
    const candidates = [
        process.env.FSX_OXMYSQL_SQLITE_DIR,
        path.resolve(PKG_ROOT, '../fsx_oxmysql_sqlite'),
        path.resolve(PKG_ROOT, '../fsx-oxmysql-sqlite'),
    ].filter(Boolean);

    for (const dir of candidates) {
        if (fs.existsSync(path.join(dir, 'server', 'index.js'))) {
            return dir;
        }
    }

    throw new Error(
        'Could not locate companion package fsx-oxmysql-sqlite. ' +
        'Clone https://github.com/MACROSSBR/fsx-oxmysql-sqlite beside this repo ' +
        'or set FSX_OXMYSQL_SQLITE_DIR.'
    );
}

export function requireOxmysql(relPath = 'server/index.js') {
    const require = createRequire(import.meta.url);
    return require(path.join(resolveOxmysqlRoot(), relPath));
}
