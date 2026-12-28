const xlsx = require('node-xlsx');
const fs = require('fs');
const path = require('path');
var _ = require('lodash');
const config = require('../config.json');
const types = require('./types');
const parser = require('./luaparser');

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

    let dest_file = path.resolve(dest, name + ".lua");
    // let resultJson = JSON.stringify(sheet, null, config.json.uglify ? 0 : 2); //, null, 2

    fs.writeFile(dest_file, sheet, err => {
      if (err) {
        console.error("error：", err);
        throw err;
      }
      console.log('exported json  -->  ', path.basename(dest_file));
    });	

  }

}



module.exports = {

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
  toLua: function (src, dest) {

    if (!fs.existsSync(dest)) {
      fs.mkdirSync(dest);
    }

    let parsed_src = path.parse(src);

    let workbook = xlsx.parse(src);

    console.log("parsing excel:", parsed_src.base);

    let settings = parser.parseSettings(workbook);

    // let parsed_workbook = parseWorkbook(workbook, dest, headIndex, path.join(dest, parsed_src.name));
    let parsed_workbook = parser.parseWorkbook(workbook, settings);

    serializeWorkbook(parsed_workbook, dest,settings);

    
  }
};