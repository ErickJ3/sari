use zed_extension_api::{self as zed, LanguageServerId, Result};

struct VoxiExtension;

impl zed::Extension for VoxiExtension {
    fn new() -> Self {
        Self
    }

    fn language_server_command(
        &mut self,
        _id: &LanguageServerId,
        worktree: &zed::Worktree,
    ) -> Result<zed::Command> {
        let command = worktree.which("voxi").ok_or(
            "voxi is not on PATH: run `dune install` in the voxi repository, \
             or add its _build/install/default/bin to PATH",
        )?;
        Ok(zed::Command {
            command,
            args: vec!["lsp".into()],
            env: worktree.shell_env(),
        })
    }
}

zed::register_extension!(VoxiExtension);
