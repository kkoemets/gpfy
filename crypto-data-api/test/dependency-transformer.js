const crypto = require('crypto');
const ts = require('typescript');

const compilerOptions = {
    allowJs: true,
    esModuleInterop: true,
    module: ts.ModuleKind.CommonJS,
    target: ts.ScriptTarget.ES2022,
};

// jsdom and puppeteer load packages that only ship ES modules. Node.js can require() them, Jest 29 cannot,
// so Jest compiles the dependencies of crypto-data to CommonJS.
module.exports = {
    process: (source, path) => ({ code: ts.transpileModule(source, { fileName: path, compilerOptions }).outputText }),
    getCacheKey: (source, path) =>
        crypto
            .createHash('sha256')
            .update([ts.version, JSON.stringify(compilerOptions), path, source].join('\0'))
            .digest('hex'),
};
