# Clean previous downloads
rm -rf Resources

mkdir -p Resources
cd Resources

# Python
curl -OL https://github.com/bummoblizard/cpython/releases/download/1.0.1/cpython.zip
unzip -q cpython.zip
rm -f cpython.zip

# llvm
for lib in ar link libLLVM lld clang nm dis llc lli opt; do
    curl -OL https://github.com/thebaselab/llvm-project/releases/download/iOS-14/$lib.xcframework.zip
    unzip -q $lib.xcframework.zip -d llvm
    rm -f $lib.xcframework.zip 
done 

# ios_system
for lib in files awk text shell tar ios_system; do
    curl -OL https://github.com/holzschu/ios_system/releases/download/v3.0.0/$lib.xcframework.zip
    unzip -q $lib.xcframework.zip -d Term
    rm -f $lib.xcframework.zip 
done

# network_ios
curl -OL https://github.com/holzschu/network_ios/releases/download/v0.2/network_ios.xcframework.zip
unzip -q network_ios.xcframework.zip -d Term
rm -f network_ios.xcframework.zip 

# Libraries that use OpenSSL (curl, SSH and Git), built by .github/workflows/openssl-libraries.yml
# That workflow sets OPENSSL_LIBRARIES to test a new build before it is published.
if [ -n "$OPENSSL_LIBRARIES" ]; then
    cp "$OPENSSL_LIBRARIES" openssl-libraries.zip
else
    curl -OL https://github.com/jrondorf/codeapp/releases/download/openssl-3.5.10-ios/openssl-libraries.zip
    echo "b141cc5637940704342896167a9fda266641d8af8d92e5088d7420ad622d3c2a  openssl-libraries.zip" \
        | shasum -a 256 -c - || exit 1
fi
mkdir -p OpenSSL
unzip -q openssl-libraries.zip -d OpenSSL
rm -f openssl-libraries.zip
mv OpenSSL/openssl.xcframework OpenSSL/libssh2.xcframework OpenSSL/curl_ios.xcframework \
    OpenSSL/ssh_cmd.xcframework Term/
mv OpenSSL/NMSSH.xcframework .
# Swift Package Manager only accepts frameworks inside of the package
rm -rf ../SwiftGit2/Clibgit2.xcframework
mv OpenSSL/Clibgit2.xcframework ../SwiftGit2/

# lg2
curl -OL https://github.com/holzschu/libgit2/releases/download/ios_1.0/lg2.xcframework.zip
unzip -q lg2.xcframework.zip -d Term
rm -f lg2.xcframework.zip

# Python auxiliaries
for lib in harfbuzz freetype libpng; do
    curl -OL https://github.com/holzschu/Python-aux/releases/download/1.0/$lib.xcframework.zip
    unzip -q $lib.xcframework.zip -d PythonAux
    rm -f $lib.xcframework.zip 
done

# Node.js
mkdir -p NodeJS
cd NodeJS
curl -OL https://github.com/jrondorf/codeapp/releases/download/node-24.24.0-ios/NodeMobile.xcframework.zip
unzip -q NodeMobile.xcframework.zip
rm -f NodeMobile.xcframework.zip
cd ..

# PHP
curl -OL https://github.com/bummoblizard/php-src/releases/download/v0.3/php.xcframework.zip
unzip -q php.xcframework.zip -d PHP
rm -f php.xcframework.zip

# Python LSP
curl -OL https://github.com/thebaselab/codeapp-python/releases/download/2024.8.15/python-lsp.zip
unzip -q python-lsp.zip
rm -f python-lsp.zip

# monaco editor, built from ./Monaco by .github/workflows/monaco.yml
# That workflow sets MONACO_BUNDLE to test a new build before it is published.
if [ -n "$MONACO_BUNDLE" ]; then
    cp "$MONACO_BUNDLE" monaco-textmate.bundle.zip
else
    curl -OL https://github.com/jrondorf/codeapp/releases/download/monaco-0.58.0/monaco-textmate.bundle.zip
    echo "293f8eef4a3f95527c5babdd1f2eb2508171eb4562af8a2d04b80fea60c4d711  monaco-textmate.bundle.zip" \
        | shasum -a 256 -c - || exit 1
fi
unzip -q monaco-textmate.bundle.zip
rm -f monaco-textmate.bundle.zip

echo "Done!"
