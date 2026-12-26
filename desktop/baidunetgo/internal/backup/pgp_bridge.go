package backup

import (
	"github.com/PILIHU2022/Software-Repo/desktop/baidunetgo/internal/pgp"
)

// init wires the internal/pgp package in, so that a run that encrypts with no
// Config.EncryptStream of its own still encrypts: the engine then calls
// pgp.Encrypt, whose ".gpg" suffix is the one Run appends to the netdisk name.
func init() {
	pgpEncrypt = pgp.Encrypt
}
