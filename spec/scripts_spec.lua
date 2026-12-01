-- The dev scripts behind `make lua-test` / `make lua-deps`, run as child processes.
local H = require("spec.helpers")

local function run(cmd, opts)
  local result = vim.system(cmd, vim.tbl_extend("force", { text = true }, opts or {})):wait()
  return result.code, (result.stdout or "") .. (result.stderr or "")
end

local LUA_TEST = H.root .. "/scripts/lua-test.sh"

describe("scripts/lua-test.sh", function()
  local dir
  before_each(function()
    dir = H.tmpdir()
  end)
  after_each(function()
    vim.fn.delete(dir, "rf")
  end)

  it("fails on an existing directory with no *_spec.lua", function()
    local code, out = run({ LUA_TEST }, { env = { LUA_SPECS = dir } })
    assert.is_not.equal(0, code)
    assert.matches("no *_spec.lua", out, 1, true)
  end)

  it("fails on a directory that does not exist", function()
    local code = run({ LUA_TEST }, { env = { LUA_SPECS = dir .. "/missing" } })
    assert.is_not.equal(0, code)
  end)

  it("follows a symlink to a spec directory and runs its specs", function()
    local real = dir .. "/real"
    local marker = dir .. "/ran"
    H.write(
      real .. "/ok_spec.lua",
      'describe("linked", function() it("ran", function() io.open("'
        .. marker
        .. '", "w"):close() end) end)\n'
    )
    vim.uv.fs_symlink(real, dir .. "/link")
    local code, out = run({ LUA_TEST }, { env = { LUA_SPECS = dir .. "/link" } })
    assert.equal(0, code, out)
    assert.is_truthy(vim.uv.fs_stat(marker), "the linked spec did not run")
  end)

  it("rejects non-ASCII letters with the allow-list error in any locale", function()
    for _, locale in ipairs({ "C", "C.UTF-8", "en_US.UTF-8" }) do
      local code, out = run({ LUA_TEST }, { env = { LUA_SPECS = "sp\xc3\xa9c", LC_ALL = locale } })
      assert.equal(2, code, locale)
      assert.matches("LUA_SPECS must be a directory named with", out, 1, true)
    end
  end)
end)

describe("scripts/lua-deps.sh", function()
  it("refuses an ignored file planted in an existing checkout", function()
    local repo = H.tmpdir()
    local function git(...)
      local code, out = run({ "git", "-C", repo, ... })
      assert.equal(0, code, out)
      return vim.trim(out)
    end
    git("init", "--quiet")
    local dep = repo .. "/.deps/plenary.nvim"
    vim.fn.mkdir(dep, "p")
    local function depgit(...)
      local code, out = run({
        "git",
        "-C",
        dep,
        "-c",
        "user.name=t",
        "-c",
        "user.email=t@t",
        ...,
      })
      assert.equal(0, code, out)
      return vim.trim(out)
    end
    depgit("init", "--quiet")
    H.write(dep .. "/.gitignore", "planted\n")
    depgit("add", ".gitignore")
    depgit("commit", "--quiet", "-m", "x")
    local rev = depgit("rev-parse", "HEAD")
    vim.fn.mkdir(repo .. "/scripts", "p")
    vim.uv.fs_copyfile(H.root .. "/scripts/lua-deps.sh", repo .. "/scripts/lua-deps.sh")
    local env = {
      PLENARY_REV = rev,
      TELESCOPE_REV = rev,
      HALI_PLENARY_DIR = "", -- empty: the script treats it as unset
      HALI_TELESCOPE_DIR = "/nonexistent",
    }
    local script = { "bash", repo .. "/scripts/lua-deps.sh" }
    local code, out = run(script, { env = env, cwd = repo })
    assert.equal(0, code, out)
    H.write(dep .. "/planted", "evil\n")
    code, out = run(script, { env = env, cwd = repo })
    assert.is_not.equal(0, code)
    assert.matches("modified", out)
    vim.fn.delete(repo, "rf")
  end)
end)
