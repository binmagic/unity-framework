const xlsx = require('node-xlsx');
const fs = require('fs');
const path = require('path');
var _ = require('lodash');
const config = require('../config.json');
const types = require('./types');
const parser = require('./parser');

const DataType = types.DataType;

// class StringBuffer {
//   constructor(str) {
//     this._str_ = [];
//     if (str) {
//       this.append(str);
//     }
//   }

//   toString() {
//     return this._str_.join("");
//   }

//   append(str) {
//     this._str_.push(str);
//   }
// }


/**
 * save workbook
 */
function serializeWorkbook(parsedWorkbook, dest, settings) {

  for (let name in parsedWorkbook) {
    let sheet = parsedWorkbook[name];

    let dest_file = path.resolve(dest, nameParse(name) + ".json");
    let resultJson = JSON.stringify(sheet, null, config.json.uglify ? 0 : 2); //, null, 2

    fs.writeFile(dest_file, resultJson, err => {
      if (err) {
        console.error("error：", err);
        throw err;
      }
      console.log('exported json  -->  ', path.basename(dest_file));
    });

  }

}


/**
 * save dts
 */
function serializeDTS(dest, settings) {

  let dts = "";

  for (let name in settings) {
    dts = formatDTS(name, settings[name]);
    let dest_file = path.resolve(dest, name + ".ts");
    fs.writeFile(dest_file, dts, err => {
      if (err) {
        console.error("error：", err);
        throw err;
      }
      console.log('exported t.ds  -->  ', path.basename(dest_file));
    });
  }


}

function serialize2CShape(dest, settings) {

  let dts = "";

  for (let name in settings) {
    dts = format2CShape(name, settings[name]);
    let dest_file = path.resolve(dest, nameParse(name) + ".cs");
    fs.writeFile(dest_file, dts, err => {
      if (err) {
        console.error("error：", err);
        throw err;
      }
      console.log('exported t.cs  -->  ', path.basename(dest_file));
    });
  }
}

function serialize2Java(dest, settings) {

  let dts = "";

  for (let name in settings) {
    dts = format2Java(name, settings[name]);
    let dest_file = path.resolve(dest, nameParse(name) + ".java");
    fs.writeFile(dest_file, dts, err => {
      if (err) {
        console.error("error：", err);
        throw err;
      }
      console.log('exported java  -->  ', path.basename(dest_file));
    });
  }
}



function nameParse(value) {
  // 将所有字符变成小写
  let names = value.toLowerCase().split("_");
  let name = "";
  for (var i = 0; i < names.length; i++) {
    name += (names[i].charAt(0).toUpperCase() + names[i].slice(1));
  }
  return name;
}


/**
 * 
 * @param {String} name the excel file name will be use on create d.ts
 * @param {Object} head the excel head will be the javescript field
 */
function formatDTS(name, setting) {
  let className = _.capitalize(name);
  let strHead = "export default class " + name + " {\r\n";
  for (let i = 0; i < setting.head.length; ++i) {
    let head = setting.head[i];
    let desc = setting.desc[i];

    if (head.name.startsWith('!')) {
      continue;
    }
    let typesDes = "any";
    switch (head.type) {
      case DataType.NUMBER:
      case DataType.FLOAT:
        {
          typesDes = "number";
          break;
        }
      case DataType.STRING:
        {
          typesDes = "string";
          break;
        }
      case DataType.BOOL:
        {
          typesDes = "boolean";
          break;
        }
      case DataType.ID:
        {
          typesDes = "string";
          break;
        }
      case DataType.ARRAY:
        {
          typesDes = "any[]";
          break;
        }
      case DataType.OBJECT:
        {
          typesDes = "any";
          break;
        }
      case DataType.UNKNOWN:
        {
          typesDes = "any";
          break;
        }
      default:
        {
          typesDes = "any";
        }
    }
    strHead += "\t//" + desc + "\r\n";
    strHead += "\t" + head.name + ": " + typesDes + " = null" + "\r\n";
  }

  setting.slaves.forEach(slave_name => {
    strHead += "\t" + slave_name + ": " + _.capitalize(slave_name) + "\r\n";
  });

  strHead += "}\r\n";
  return strHead;
}

function format2CShape(name, setting) {
  let haveObject = false;
  let className = nameParse(name);//_.capitalize(name);
  let strHead = "public class " + className + " : BaseConfig {\r\n";
  for (let i = 0; i < setting.head.length; ++i) {
    let head = setting.head[i];
    let desc = setting.desc[i];

    if (head.name.startsWith('!') || head.name == "id") {
      continue;
    }
    let typesDes = "object";
    switch (head.type) {
      case DataType.NUMBER:
      case "int":
        {
          typesDes = "int";
          break;
        }
      case DataType.FLOAT:
        {
          typesDes = "float";
          break;
        }
      case DataType.STRING:
        {
          typesDes = "string";
          break;
        }
      case DataType.BOOL:
        {
          typesDes = "bool";
          break;
        }
      case DataType.ID:
        {
          typesDes = "string";
          break;
        }
      case DataType.ARRAY:
      case DataType.INT_ARRAY:
        {
          typesDes = "int[]";
          break;
        }
      case DataType.ARRAY2:
        {
          typesDes = "int[,]";
          break;
        }
      case DataType.FLOAT_ARRAY2:
        {
          typesDes = "float[,]";
          break;
        }
      case DataType.STRING_ARRAY2:
        {
          typesDes = "string[,]";
          break;
        }
      case DataType.FLOAT_ARRAY:
        {
          typesDes = "float[]";
          break;
        }
      case DataType.STRING_ARRAY:
        {
          typesDes = "string[]";
          break;
        }
      case DataType.OBJ_ARRAY:
        {
          if (className == "EventConfig") {
            typesDes = "JObject[]";
            if (!haveObject) {
              haveObject = true;
              strHead = "using Newtonsoft.Json.Linq;\r\n" + strHead;
            }
          }
          else {
            typesDes = nameParse(head.name);
            typesDes = typesDes.replace(/\d+$/, "") + "[]";
          }
          break;
        }
      case DataType.OBJECT:
        {
          if (className == "EventConfig") {
            typesDes = "JObject";
            if (!haveObject) {
              haveObject = true;
              strHead = "using Newtonsoft.Json.Linq;\r\n" + strHead;
            }
          }
          else {
            typesDes = nameParse(head.name);
            typesDes = typesDes.replace(/\d+$/, "");
          }
          break;
        }
      case DataType.UNKNOWN:
        {
          typesDes = "object";
          break;
        }
      default:
        {
          typesDes = "object";
        }
    }
    strHead += "\t//" + desc + "\r\n";
    strHead += "\tpublic " + typesDes + " " + head.name + ";" + "\r\n";
  }

  setting.slaves.forEach(slave_name => {
    strHead += "\tpublic " + _.capitalize(slave_name) + " " + slave_name + ";\r\n";
  });

  strHead += "}\r\n";
  return strHead;
}

function format2Java(name, setting) {
  let haveObject = false;
  let className = nameParse(name);//_.capitalize(name);
  let strHead = "package com.im30.doomsday.common.config.json;\nimport lombok.Data;\n@Data\npublic class " + className + " {\n";
  for (let i = 0; i < setting.head.length; ++i) {
    let head = setting.head[i];
    let desc = setting.desc[i];

    if (head.name.startsWith('!')) {
      continue;
    }
    let typesDes = "object";
    switch (head.type) {
      case DataType.NUMBER:
      case "int":
        {
          typesDes = "int";
          break;
        }
      case DataType.FLOAT:
        {
          typesDes = "float";
          break;
        }
      case DataType.STRING:
        {
          typesDes = "String";
          break;
        }
      case DataType.BOOL:
        {
          typesDes = "boolean";
          break;
        }
      case DataType.ID:
        {
          typesDes = "String";
          break;
        }
      case DataType.ARRAY:
      case DataType.INT_ARRAY:
        {
          typesDes = "int[]";
          break;
        }
      case DataType.ARRAY2:
        {
          typesDes = "int[][]";
          break;
        }
      case DataType.FLOAT_ARRAY:
        {
          typesDes = "float[]";
          break;
        }
      case DataType.STRING_ARRAY:
        {
          typesDes = "String[]";
          break;
        }
      case DataType.FLOAT_ARRAY2:
        {
          typesDes = "float[][]";
          break;
        }
      case DataType.STRING_ARRAY2:
        {
          typesDes = "String[][]";
          break;
        }
      case DataType.OBJ_ARRAY:
        {
          typesDes = nameParse(head.name);
          typesDes = typesDes.replace(/\d+$/, "") + "[]";
          break;
        }
      case DataType.OBJECT:
        {
          typesDes = nameParse(head.name);
          typesDes = typesDes.replace(/\d+$/, "");
          break;
        }
      case DataType.UNKNOWN:
        {
          typesDes = "Object";
          break;
        }
      default:
        {
          typesDes = "Object";
        }
    }
    strHead += "\t//" + desc + "\n";
    strHead += "\tprivate  final " + typesDes + " " + head.name + ";" + "\n";
  }

  setting.slaves.forEach(slave_name => {
    strHead += "\tprivate " + _.capitalize(slave_name) + " " + slave_name + ";\n";
  });

  strHead += "}\n";
  return strHead;
}

module.exports = {

  nameParse: nameParse,

  /**
   * convert xlsx file to json and save it to file system.
   * @param  {String} src path of .xlsx files.
   * @param  {String} dest       directory for exported json files.
   * @param  {Number} headIndex      index of head line.
   * @param  {String} separator      array separator.
   *
   * excel structure
   * workbook > worksheet > table(row column)
   */
  toJson: function (src, dest, destts, destcs, destjava) {

    if (!fs.existsSync(dest)) {
      fs.mkdirSync(dest);
    }

    let parsed_src = path.parse(src);

    let workbook = xlsx.parse(src);

    console.log("parsing excel:", parsed_src.base);

    let settings = parser.parseSettings(workbook);

    // let parsed_workbook = parseWorkbook(workbook, dest, headIndex, path.join(dest, parsed_src.name));
    let parsed_workbook = parser.parseWorkbook(workbook, settings);

    serializeWorkbook(parsed_workbook, dest, settings);

    if (config.ts) {
      serializeDTS(destts, settings);
    }
    if (config.cs) {
      serialize2CShape(destcs, settings);
    }
    if (config.java) {
      serialize2Java(destjava, settings);
    }
  }
};