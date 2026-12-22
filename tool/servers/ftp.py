"""Test FTP servers: plain on 2121, explicit TLS on 2122. Usage: ftp.py ROOT CERT"""
import sys
from pyftpdlib.authorizers import DummyAuthorizer
from pyftpdlib.handlers import FTPHandler, TLS_FTPHandler
from pyftpdlib.servers import FTPServer
from pyftpdlib.ioloop import IOLoop

root, cert = sys.argv[1:3]
loop = IOLoop()
for base, port in ((FTPHandler, 2121), (TLS_FTPHandler, 2122)):
    auth = DummyAuthorizer()
    auth.add_user("ingun", "secret", root, perm="elradfmwMT")
    h = type("H%d" % port, (base,), {"authorizer": auth})
    if base is TLS_FTPHandler:
        h.certfile = cert
        h.tls_control_required = h.tls_data_required = True
    FTPServer(("127.0.0.1", port), h, ioloop=loop)
loop.loop()
