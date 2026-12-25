const xlsx = require('./lib/xlsx-to-json.js');
const xlsxLua = require('./lib/xlsx-to-lua.js');
const jsonXlsx = require('./lib/json-to-xlsx.js');
const luaXlsx = require('./lib/lua-to-xlsx.js');
const fs = require('fs');
const path = require('path');
const glob = require('glob');
const config = require('./config.json');

/**
 * all commands
 */
let commands = {
  "--help": {
    "alias": ["-h"],
    "desc": "show this help manual.",
    "action": showHelp
  },
  "--export": {
    "alias": ["-e"],
    "desc": "export excel to json. --export [files]",
    "action": exportJson,
    "default": true
  },
  "--import": {
    "alias": ["-i"],
    "desc": "restore json/lua to excel. --import [files or dirs]",
    "action": importJson
  }
};

let alias_map = {}; // mapping of alias_name -> name
let parsed_cmds = []; //cmds of parsed out.

// process.on('uncaughtException', function(err) {
//     console.log('error: ' + err);
// });

//cache of command's key ("--help"...)
let keys = Object.keys(commands);

for (let key in commands) {
  let alias_array = commands[key].alias;
  alias_array.forEach(e => {
    alias_map[e] = key;
  });
}

parsed_cmds = parseCommandLine(process.argv);

// console.log("%j", parsed_cmds);

parsed_cmds.forEach(function (e) {
  exec(e);
});


/**
 * export json
 * args: --export [cmd_line_args] [.xlsx files list].
 */
function exportJson(args) {

  if (typeof args === 'undefined' || args.length === 0) {
    glob(config.xlsx.src, function (err, files) {
      if (err) {
        console.error("exportJson error:", err);
        throw err;
      }

      files.forEach(item => {
        xlsx.toJson(
          path.join(__dirname, item), 
          path.join(__dirname, config.xlsx.dest),
          path.join(__dirname, config.xlsx.destts),
          path.join(__dirname, config.xlsx.destcs),
          path.join(__dirname, config.xlsx.destjava),
          );
		if (config.lua) {
			xlsxLua.toLua(path.join(__dirname, item), path.join(__dirname, config.xlsx.dest1));
		}
      });

    });
  } else {
    if (args instanceof Array) {
      args.forEach(item => {
        xlsx.toJson(path.join(__dirname, item), path.join(__dirname, config.xlsx.dest));
		if (config.lua) {
			xlsxLua.toLua(path.join(__dirname, item), path.join(__dirname, config.xlsx.dest1));
		}
      });
    }
  }
}

/**
 * 列出目录下指定扩展名的文件
 */
function listFiles(dir, ext) {
  if (!fs.existsSync(dir)) {
    return [];
  }
  return fs.readdirSync(dir)
    .filter(f => path.extname(f).toLowerCase() === ext)
    .map(f => path.join(dir, f));
}

/**
 * restore json / lua to xlsx
 * args: --import [.json/.lua files or directories].
 */
function importJson(args) {

  let jsonFiles = [];
  let luaFiles = [];

  if (typeof args === 'undefined' || args.length === 0) {
    jsonFiles = listFiles(path.join(__dirname, config.xlsx.dest), '.json');
    luaFiles = listFiles(path.join(__dirname, config.xlsx.dest1), '.lua');
  } else {
    args.forEach(item => {
      // import.bat 会切换到工具目录，相对路径按调用时的目录解析
      // windows 下 "D:\dir\" 结尾的 \" 会被当成转义的引号，去掉多出来的引号
      item = item.replace(/"+$/, '');
      let file = path.resolve(process.env.XLSX2JSON_CWD || process.cwd(), item);
      if (!fs.existsSync(file)) {
        console.error('文件不存在:', file);
      } else if (fs.statSync(file).isDirectory()) {
        jsonFiles = jsonFiles.concat(listFiles(file, '.json'));
        luaFiles = luaFiles.concat(listFiles(file, '.lua'));
      } else if (path.extname(file).toLowerCase() === '.lua') {
        luaFiles.push(file);
      } else if (path.extname(file).toLowerCase() === '.json') {
        jsonFiles.push(file);
      } else {
        console.error('只支持 .json / .lua 文件:', file);
      }
    });
  }

  if (jsonFiles.length === 0 && luaFiles.length === 0) {
    console.error('没有找到要还原的 json / lua 文件');
    return;
  }

  let templateFiles = glob.sync(config.xlsx.src, { cwd: __dirname }).map(f => path.join(__dirname, f));
  let dest = path.join(__dirname, config.xlsx.restore || './restore');

  if (jsonFiles.length > 0) {
    jsonXlsx.toXlsx(jsonFiles, templateFiles, dest);
  }
  if (luaFiles.length > 0) {
    luaXlsx.toXlsx(luaFiles, templateFiles, path.join(dest, 'lua_new'), path.join(dest, 'lua_template'));
  }
}

/**
 * show help
 */
function showHelp() {
  let usage = "usage: \n";
  for (let p in commands) {
    if (typeof commands[p] !== "function") {
      usage += "\t " + p + "\t " + commands[p].alias + "\t " + commands[p].desc + "\n ";
    }
  }

  usage += "\nexamples: ";
  usage += "\n\n $node index.js --export\n\tthis will export all files configed to json.";
  usage += "\n\n $node index.js --export ./excel/foo.xlsx ./excel/bar.xlsx\n\tthis will export foo and bar xlsx files.";
  usage += "\n\n $node index.js --import\n\tthis will restore all json (./configs) and lua (./lua) files to xlsx.";
  usage += "\n\n $node index.js --import ./configs/foo.json ./lua/bar.lua\n\tthis will restore foo json and bar lua files to xlsx.";
  usage += "\n\n $node index.js --import \"D:/LuaDatatable\"\n\tthis will restore all json and lua files in the directory.";

  console.log(usage);
}


/**************************** parse command line *********************************/

/**
 * execute a command
 */
function exec(cmd) {
  if (typeof cmd.action === "function") {
    cmd.action(cmd.args);
  }
}


/**
 * parse command line args
 */
function parseCommandLine(args) {

  let parsed_cmds = [];

  if (args.length <= 2) {
    parsed_cmds.push(defaultCommand());
  } else {

    let cli = args.slice(2);

    let pos = 0;
    let cmd;

    cli.forEach(function (element, index, array) {

      //replace alias name with real name.
      if (element.indexOf('--') === -1 && element.indexOf('-') === 0) {
        cli[index] = alias_map[element];
      }

      //parse command and args
      if (cli[index].indexOf('--') === -1) {
        cmd.args.push(cli[index]);
      } else {

        if (keys[cli[index]] === "undefined") {
          throw new Error("not support command:" + cli[index]);
        }

        pos = index;
        cmd = commands[cli[index]];
        if (typeof cmd.args === 'undefined') {
          cmd.args = [];
        }
        parsed_cmds.push(cmd);
      }
    });
  }

  return parsed_cmds;
}

/**
 * default command when no command line argas provided.
 */
function defaultCommand() {
  if (keys.length <= 0) {
    throw new Error("Error: there is no command at all!");
  }

  for (let p in commands) {
    if (commands[p]["default"]) {
      return commands[p];
    }
  }

  if (keys["--help"]) {
    return commands["--help"];
  } else {
    return commands[keys[0]];
  }
}

/*************************************************************************/