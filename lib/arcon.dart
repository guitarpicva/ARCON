import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:convert/convert.dart';
import 'package:libserialport/libserialport.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_web_socket/shelf_web_socket.dart';

class ARCON {
  String version = '0.1.1';
  String freqPrefixA = '';
  String freqPrefixB = '';
  String freqSuffix = '';
  String freqType = '';
  String radioAddress = '';
  String radioFile = '';
  String radioName = '???';
  String serialFlowControl = 'No Flow Control';
  String serialParams = '8N1';
  String pttOn = '';
  String pttOff = '';
  String pttData = '';
  String splitOn = '';
  String splitOff = '';
  String splitToggle = '';
  String toVFOA = '';
  String toVFOB = '';
  String autoTune =
      ''; // which mode is in use -- compare reply to modeList values
  String modeQuery = '';
  String indata = ''; // for reading the data from the radio control port
  String vfoQuery = ''; // which vfo is in use
  String vfoAFreq = ''; // query VFO A frequency
  String vfoBFreq = ''; // query VFO B frequency
  String vfoAResponse =
      ''; // expected response for VFO query where curr vfo is A
  String vfoBResponse =
      ''; // expected response for VFO B query where curr vfo is B
  String vfoAFreqResponse = ''; // expected respoinse for VFO A frequency query
  String vfoBFreqResponse = ''; // expected respoinse for VFO B frequency query
  String modeResponsePrefix =
      ''; // expected prefix of mode query reply // MDO for test only
  /// [modeList] is a Map of modes defined for this radio.  Users may add modes
  /// to the list with custom names for special use purposes.
  Map<String, String> modeList = <String, String>{};

  /// [userCommands] is a Map of key = command name and value = actual command to send
  /// for user or community created commands.
  Map<String, String> userCommands =
      <String, String>{}; // list of user created commands
  final String crlf = '\r\n';
  int freqLength = 10; // most common value
  int radioTcpPortNumber = 23;
  int serverListenPortNumber = 19791;
  int serialBaudRate = 19200;
  int txTail = 20;
  int interCmdDelay =
      75; // ms to wait between sending a list of commands to radio
  bool isTcp = false;
  bool bStartTcpServer = true; // hard coded on for now
  bool bStartWebsocketServer = false; // def. do not start websocket server
  bool bCmdDebug = false; // user can turn it on via the TCP client
  bool bClientConnected = false; // when a TCP control client is connected, true
  bool bCurrVfoA = true; // is the current VFO a (true) or b (false)
  /// [bSecureClient]. If true, use a TLS SecureServerSocket instead of
  /// a std ServerSocket -- TLS CONNECTIVITY NOT YET FUNCTIONAL
  bool bSecureClient = false;
  late SerialPort serial; // possible Serial connection to radio
  late Socket socket; // possible TCP control connection to radio
  late SecureSocket sclient; // TLS covered client connection
  late Socket client; // TCP connection to arcon server
  late StreamSink wsClientStreamSink; // WebSocket sink for sending back
  List<int> clientBytes = <int>[];
  // List<int> inbytes = <int>[]; // no longer used
  List<String> cmdLines = <String>[];
  List<String> setupLines = <String>[];

  final String clientHelpText =
      'ARCON Client Help\n\nCommand List:\nptton\npttoff\npttdata\nvfoafreq\nvfobfreq\nspliton\nsplitoff\ntovfoa\ntovfob\nautotune\nquit\n\nQuery Commands:\n?mode\n?vfo\n?vfoa\n?vfob\n';

  ARCON(
    String radioFilename, {
    bool tcpServer = true,
    bool websocket = false,
    int serverPortNumber = 19791,
    String address = '',
    String port = '',
    bool secure = false,
  }) {
    print('RadioFile: $radioFilename');
    radioFile = radioFilename;
    bStartTcpServer = tcpServer;
    bStartWebsocketServer = websocket;
    bSecureClient = secure;
    serverListenPortNumber = serverPortNumber;

    // load the model for the radio to connect to
    loadRadioFile();
    // print('radioAddress: $radioAddress - serialBaudRate: $serialBaudRate - radioTcpPortNumber: $radioTcpPortNumber');
    if (address.isNotEmpty) {
      radioAddress = address;
    }
    if (port.isNotEmpty) {
      if (isTcp) {
        radioTcpPortNumber = int.parse(port);
      } else {
        serialBaudRate = int.parse(port);
      }
    }
    print(
      '\x1b[35mAddress: $radioAddress -- port: $radioTcpPortNumber baud: $serialBaudRate\x1b[0m]',
    );
    // start the connection to the radio
    startControlConnection();
    // if we wish to start the control TCP
    // server do so now.
    if (bStartTcpServer) {
      startARCONServer();
    }
    if (bStartWebsocketServer) {
      startWebsocketServer();
    }
  }

  /// Start the TCP socket server awaiting a connection from a TCP client
  /// socket which processes action commands and query commands from the user
  /// space.  Client may connect plain or secure (TLS).
  Future<void> startARCONServer() async {
    // only one active connection to the radio (for now)
    // TEST
    // currently coded to use only the localhost cert/chain/privkey below
    // bSecureClient = true;
    // END TEST
    print("Start ARCON TCP Server -- ${bSecureClient ? "SECURE" : "CLEAR"}");
    if (bSecureClient) {
      var context = SecurityContext.defaultContext;
      context.minimumTlsProtocolVersion = TlsProtocolVersion.tls1_2;
      context.setTrustedCertificates('localhost/localhostca.pem');
      context.useCertificateChain('localhost/localhostcrt.pem');
      context.usePrivateKey('localhost/localhostprivkey.pem');
      // context.allowLegacyUnsafeRenegotiation = true;
      var server = await SecureServerSocket.bind(
        InternetAddress.anyIPv4,
        19791,
        context,
        requestClientCertificate: false,
        requireClientCertificate: false,
        shared: false,
      );
      server.listen(
        (client) {
          newSecureConnection(client);
          client.write(
            '\x1b[31mTLS: Welcome to ARCON $version at TLS ${client.remoteAddress.address}:${client.port}${crlf}Radio File: $radioFile$crlf\x1b[0m',
          );
        },
        onError: ((e) {
          print(e);
        }),
      );
    } else {
      // plain TCP socket
      var server = await ServerSocket.bind(
        InternetAddress.anyIPv4,
        19791,
        shared: false,
      );
      server.listen(
        (client) {
          newConnection(client);
          client.write(
            '\x1b[35mWelcome to ARCON $version at ${client.remoteAddress.address}:${client.port}${crlf}Radio File: $radioFile$crlf\x1b[0m',
          );
        },
        onDone: () => print('server socket done...'),
        onError: (e) {
          print('server socket error: ${e.toString()}');
        },
      );
    }
  }

  Future<void> startWebsocketServer() async {
    print('Start ARCON Websocket server -- CLEAR');
    var wsHandler = webSocketHandler((webSocket, _) {
      wsClientStreamSink = webSocket.sink;
      bClientConnected = true;
      print('wsClientStreamSink: $wsClientStreamSink');
      webSocket.stream.listen((message) {
        print('ws message: $message');
        handleClientCommands(<String>[message]);
      });
    });

    shelf_io.serve(wsHandler, 'localhost', 19792).then((server) {
      print('Serving at ws://${server.address.host}:${server.port}');
    });
  }

  void writeToClient(List<int> data) {
    //print('writeToClient: $data $bStartTcpServer $bStartWebsocketServer');
    if (bStartTcpServer) {
      // print('to tcp server');
      if (bSecureClient && bClientConnected) {
        try {
          sclient.add(data);
        } catch (e) {
          print('TLS socket send error: $e');
        }
      } else if (bClientConnected) {
        try {
          client.add(data);
        } catch (e) {
          print('TCP socket send error: $e');
        }
      }
    }
    if (bStartWebsocketServer && bClientConnected) {
      //print('to websocket');
      try {
        wsClientStreamSink.add(data);
      } catch (e) {
        print('websocket send error:  $e');
      }
    }
  }

  /// A TCP connection has arrived at the TCP server so make it the active
  /// connection for commands and queries.
  void newConnection(Socket clientSocket) {
    client = clientSocket;
    client.setOption(SocketOption.tcpNoDelay, true);
    print('TCP client connected...');
    bClientConnected = true;
    client.listen(
      (Uint8List data) async {
        processClientData(data);
      },
      cancelOnError: false,
      onError: (error) {
        print('TCP client error: $error');
      },
      onDone: () {
        print('TCP client finished...');
        // client.close();
        bClientConnected = false;
      },
    );
  }

  /// A TCP connection has arrived at the TCP server so make it the active
  /// connection for commands and queries.
  void newSecureConnection(SecureSocket clientSocket) {
    sclient = clientSocket;
    sclient.setOption(SocketOption.tcpNoDelay, true);
    print(sclient.selectedProtocol);
    print('TCP client connected...');
    bClientConnected = true;
    sclient.listen(
      (Uint8List data) async {
        processClientData(data);
      },
      cancelOnError: false,
      onError: (error) {
        print('TCP client error: $error');
      },
      onDone: () {
        print('TCP client finished...');
        // sclient.close();
        bClientConnected = false;
      },
    );
  }

  /// Process data arriving on the TCP control socket connection.  Incoming
  /// data is passed to [handleClientCommands] which in turn may pass query
  /// commands to [queryCmd].
  void processClientData(Uint8List data) {
    // This is an ASCII command port only, so split the commands
    // on line end and pass to handler function [handleClientcommands].
    //print('got client data: $data');
    var inbytes = String.fromCharCodes(data.toList());
    List<String> cmds = inbytes.split('\n');
    //print(cmds);
    handleClientCommands(cmds);
  }

  /// When the user sends an action command, perform the appropriate things
  /// at the radio device to satisfy that action.
  void handleClientCommands(final List<String> cmds) {
    cmds.removeWhere((item) => item.trim().isEmpty);
    for (String cmd in cmds) {
      print('handleClientCommands: $cmd');
      if (cmd.startsWith("?")) {
        // send to the query handler
        queryCmd(cmd.substring(1));
        continue;
      }
      if (cmd.startsWith("ptton")) {
        sendPttOn();
      } else if (cmd.startsWith("pttdata")) {
        sendPttData();
      } else if (cmd.startsWith("pttoff")) {
        sendPttOff();
      } else if (cmd.startsWith("vfoafreq")) {
        List<String> parts = cmd.split(' ');
        print('Parts:$parts');
        if (parts.length < 2) {
          return;
        }
        final String freq = parts[1].trim();
        if (freq.isEmpty) {
          return;
        }
        sendSetVFOFreq(freq, vfo: 0);
      } else if (cmd.startsWith("vfobfreq")) {
        List<String> parts = cmd.split(' ');
        print('parts: $parts');
        if (parts.length < 2) {
          return;
        }
        final String freq = parts[1].trim();
        if (freq.isEmpty) {
          return;
        }
        sendSetVFOFreq(freq, vfo: 1);
      } else if (cmd.startsWith("mode")) {
        List<String> parts = cmd.split(' ');
        if (parts.length < 2) {
          return;
        }
        final String mode = parts[1].trim().toUpperCase();
        if (mode.isNotEmpty) {
          print('sendSetMode: $mode');
          sendSetMode(mode);
        } else {
          print('mode is empty...:(');
        }
      } else if (cmd.startsWith("tovfoa")) {
        sendToVFOA();
      } else if (cmd.startsWith("tovfob")) {
        print('trapped client cmd: tovfob');
        sendToVFOB();
      } else if (cmd.startsWith("autotune")) {
        sendAutoTune();
      } else if (cmd.startsWith("setuplines")) {
        sendSetupLines();
      } else if (cmd.startsWith("spliton")) {
        sendSplitOn();
      } else if (cmd.startsWith("splitoff")) {
        sendSplitOff();
      } else if (cmd.startsWith("splittoggle")) {
        sendSplitToggle();
      } else if (cmd.startsWith("help")) {
        writeToClient(clientHelpText.codeUnits);
      } else if (cmd.startsWith("user ")) {
        processUserCommand(cmd.split(' ')[1].trim());
      } else if (cmd.startsWith("radiofile")) {
        List<String> parts = cmd.trim().split(' ');
        if (parts.length > 1) {
          // load the new path to the new RSON file
          radioFile = parts[1].trim();
          var msg = 'Loading radiofile $radioFile...$crlf';
          writeToClient(msg.codeUnits);
        }
        loadRadioFile();
      } else if (cmd.startsWith("restart")) {
        startOver(radioFile);
        var msg = 'restarting $radioFile$crlf';
        writeToClient(msg.codeUnits);
        //print('restart with current radio file ${radioFile.split("/").last}');
        return; // just in case things are added after this
      } else if (cmd.startsWith("debug")) {
        List<String> parts = cmd.toLowerCase().split(' ');
        print('debug parts: $parts');
        if (parts.length > 1) {
          // print('parts.length: ${parts.length}');
          // print('parts[1]: ${parts[1]} -- ${parts[1].trim() == 'on'}');
          bCmdDebug = (parts[1].trim() == 'on');
          var msg = 'cmd debug: ${parts[1]}$crlf';
          writeToClient(msg.codeUnits);
        }
        // print('debug: $bCmdDebug');
      } else if (cmd.startsWith("version")) {
        writeToClient('ARCON version: $version -- $radioName\n'.codeUnits);
      } else if (cmd.startsWith('quit')) {
        writeToClient('Closed ARCON Control Connection...$crlf'.codeUnits);
        if (bSecureClient) {
          sclient.destroy();
        } else {
          client.destroy();
        }
      } else if (bCmdDebug) {
        print('debug on: send raw command: ${cmd.codeUnits}');
        // print('debug cmd: $cmd$freqSuffix');
        if (cmd.trim().isNotEmpty) {
          cmdLines.add('${cmd.trim()}$freqSuffix');
          sendCommands();
        }
      }
    }
  }

  /// User commands are looked up and processed here.
  /// the userCommand array has been sent to a SplayTreeMap sorted on command
  /// name key.
  void processUserCommand(String cmd) {
    // send the command(s) represented by this user command name
    // print('processUserCommand: $cmd');
    // print('userCommands: $userCommands');
    if (userCommands.containsKey(cmd)) {
      var val = userCommands[cmd];
      // print('val: $val');
      for (var v in val!.split(',')) {
        print('v: $v');
        cmdLines.add('$v$freqSuffix');
      }
      sendCommands();
    }
  }

  /// When the user sends a query command on the server socket, then this
  /// function decides what to do with the command and may or may not direct
  /// the radio device in some way.
  void queryCmd(final String cmd) {
    String out;
    // decide which query cmd to use based on the API command passed
    if (cmd.trim().isEmpty) {
      return;
    }
    out = cmd.toUpperCase();
    if (cmd.startsWith("vfoa")) {
      out = vfoAFreq;
      print('vfoAFreq: $vfoAFreq');
    } else if (cmd.startsWith("vfob")) {
      out = vfoBFreq;
    } else if (cmd.startsWith("vfo")) {
      out = vfoQuery;
      if (out.isEmpty) {
        writeToClient(bCurrVfoA ? "vfoa\n".codeUnits : "vfob\n".codeUnits);
        return; // if radio with no a/b, we're done based on tracked vfoa/b bool
      }
    } else if (cmd.startsWith("mode")) {
      out = modeQuery;
      // print('mode query: $out');
    } else {
      return;
    } // un-recognized query command
    // load the command(s) and send them
    for (String line in out.split(',')) {
      cmdLines.add('$line$freqSuffix');
    }
    sendCommands();
    // print('queryCommands: $cmdLines ${cmdLines.length}');
  }

  /// A [List<String>] of commands, [cmdList] is cycled through with an
  /// interstitial wait time to allow the radio to send more than one command
  /// in a row effectively.
  void sendCommands() {
    // send first command from cmdLines and remove first
    // print('interCmdDelay: $interCmdDelay');
    Timer.periodic(Duration(milliseconds: interCmdDelay), (t) {
      print('cmd timer pop -- $cmdLines');
      if (cmdLines.isEmpty) {
        t.cancel();
        return;
      }
      if (freqType == "CAT") {
        // ASCII commands as is
        var cmd = Uint8List.fromList(cmdLines[0].codeUnits);
        print('sendCommands: cat command -- ${cmdLines[0]}');
        // print(cmd); // to check for freqSuffix on the end
        sendRadioCommand(cmd);
      } else {
        // CI-V or BCD
        // hex encoded binary in hex, so test for proper length
        // multiple of two (2)
        if (cmdLines[0].length % 2 == 0) {
          var fromhex = hex.decode(cmdLines[0]);
          var cmd = Uint8List.fromList(fromhex);
          sendRadioCommand(cmd);
        } // otherwise if bad format, do nothing and just remove the
        // cmdLine[0] in the next step
      }
      cmdLines.removeAt(0);
      if (cmdLines.isEmpty) {
        t.cancel();
      }
    });
  }

  /// Given a possibly new RSON filename, restart the system.
  Future<void> startOver(final String radioFilename) async {
    if (isTcp) {
      // await socket.flush();
      socket.destroy();
    } else {
      serial.close();
    }

    // load the model for the radio to connect to
    loadRadioFile();
    // restart the connection to the configured radio device
    startControlConnection();
  }

  /// Load the configured RSON radio file.  This does NOT reconfigure the
  /// ARCON system.  This function is called at startup and also by the
  /// handleUserData() function when "restart" command has been sent.
  /// If the user loads a new radio file and then calls "restart", THEN
  /// the ARCON system should be built back up in the new configuration.  All
  /// connections to radio devices are torn down and re-made.
  void loadRadioFile() {
    // using radioFile path, set up all instance variables
    var f = File(radioFile);
    if (f.existsSync()) {
      var jsonin = f.readAsBytesSync().toList();
      String jsonString = String.fromCharCodes(jsonin);
      final Map<String, Object?> jsonMap =
          jsonDecode(jsonString) as Map<String, dynamic>;
      // print('json Decoded: $jsonMap');
      radioName = jsonMap['radioName'].toString();
      isTcp = jsonMap['connectionMethod'].toString() == "SERIAL" ? false : true;
      radioAddress = jsonMap['radioAddress'].toString();
      serialBaudRate = int.parse(jsonMap['serialBaudRate'].toString());
      serialParams = jsonMap['serialParams'].toString();
      serialFlowControl = jsonMap['serialFlowControl'].toString();
      radioTcpPortNumber = int.parse(jsonMap['radioTcpPortNumber'].toString());
      List<String> sltmp = jsonMap['initialSetup'].toString().split(",");
      setupLines.clear();
      for (String s in sltmp) {
        if (s.trim().isNotEmpty) {
          setupLines.add(s);
        }
      }
      interCmdDelay = int.tryParse(jsonMap['interCmdDelay'].toString()) ?? 75;
      pttOn = jsonMap['pttOn'].toString();
      pttOff = jsonMap['pttOff'].toString();
      pttData = jsonMap['pttData'].toString();
      txTail = int.parse(
        jsonMap['txTail'].toString(),
      ); // def. 20 ms for bad/missing value
      splitOn = jsonMap['splitOn'].toString();
      splitOff = jsonMap['splitOff'].toString();
      toVFOA = jsonMap['toVFOA'].toString();
      toVFOB = jsonMap['toVFOB'].toString();
      autoTune = jsonMap['autoTune'].toString();
      // now the list of modes
      var modetmp = jsonMap['modeList'] as Map;
      modeList.clear();
      if (modetmp.isNotEmpty) {
        for (String key in modetmp.keys) {
          modeList[key] = modetmp[key];
        }
        // print('modeList: $modeList');
      }
      var freqtmp = jsonMap['frequencyControl'] as Map;
      if (freqtmp.isNotEmpty) {
        freqLength = int.parse(freqtmp['numDigits'].toString());
        freqType = freqtmp['order'].toString();
        freqPrefixA = freqtmp['prefixA'].toString();
        freqPrefixB = freqtmp['prefixB'].toString();
        freqSuffix = freqtmp['suffix'].toString();
      }
      var queryValues = jsonMap['queryCommands'] as Map;
      if (queryValues.isNotEmpty) {
        modeQuery = queryValues['mode'].toString();
        modeResponsePrefix = queryValues['modeResponsePrefix'].toString();
        vfoQuery = queryValues['vfo'].toString();
        vfoAResponse = queryValues['vfoAResponse'].toString();
        vfoBResponse = queryValues['vfoBResponse'].toString();
        vfoAFreqResponse = queryValues['vfoAFreqResponse'].toString();
        vfoBFreqResponse = queryValues['vfoBFreqResponse'].toString();
        vfoAFreq = queryValues['vfoAFreq'].toString();
        vfoBFreq = queryValues['vfoBFreq'].toString();
      }
      var usercmds = jsonMap['userCommands'] as List;
      userCommands.clear();
      for (var i = 0; i < usercmds.length; ++i) {
        // print('usercmds[$i]: ${usercmds[i]}');
        var ucmdmap = usercmds[i];
        print('ucmdmap: $ucmdmap');
        userCommands[ucmdmap.keys.first] = ucmdmap[ucmdmap.keys.first];
      }
      print('userCommands: $userCommands');
      //     // may wish to add ad-hoc mode list here later, from a new
      //     // section of the JSON maybe called userModeList {}
      // print('Radio Name:$radioName');
      // print('TCP Radio? $isTcp');
      // print('setup: $setupLines');
      // print('pttOn: $pttOn');
      // print('pttOff: $pttOff');
      // print('txTail: $txTail');
      // print('splitOn: $splitOn');
      // print('splitOff: $splitOff');
      // print('radioTcpPortNumber: $radioTcpPortNumber');
      // print('freqType: $freqType');
      // print('freqLength: $freqLength');
      // print('freqPrefix: $freqPrefixA $freqPrefixB');
      // print('freqSuffix: $freqSuffix');
      // print('modeList: $modeList');
      // print('modeQuery: $modeQuery');
      // print('modeResponsePrefix: $modeResponsePrefix');
      // print('vfoQuery: $vfoQuery');
      // print('vfoAResponse: $vfoAResponse');
      // print('vfoBResponse: $vfoBResponse');
      // print('vfoAFreq: $vfoAFreq');
      // print('vfoBFreq: $vfoBFreq');
      // print('toVFOA: $toVFOA');
      // print('toVFOb: $toVFOB');
    }
  }

  /// Send the configured set of commands for when first connecting to the
  /// radio device in order to get it into a proper configuration for use.
  void sendSetupLines() {
    //print('Send setup lines $setupLines');
    for (final String line in setupLines) {
      // print('setupLine: $line');
      // print('sendSetupLines: build: $line$freqSuffix');
      cmdLines.add('$line$freqSuffix');
    }
    // [sendCommands] manages a timer to space out the commands until done, then cancels the
    // timer.
    sendCommands();
  }

  /// Send the configured PTT ON command
  void sendPttOn() {
    for (String line in pttOn.split(',')) {
      cmdLines.add('$line$freqSuffix');
    }
    // cmdLines = pttOn.split(',');
    print('cmdLines for pttOn: $pttOn $cmdLines');
    sendCommands();
  }

  /// Send the configured PTT OFF command
  void sendPttOff() {
    for (String line in pttOff.split(',')) {
      cmdLines.add('$line$freqSuffix');
    }
    sendCommands();
  }

  /// Send the configured Data mode PTT command (if possible)
  void sendPttData() {
    for (String line in pttData.split(',')) {
      cmdLines.add('$line$freqSuffix');
    }
    sendCommands();
  }

  /// Send the configured split VFO ON command
  void sendSplitOn() {
    for (String line in splitOn.split(',')) {
      cmdLines.add('$line$freqSuffix');
    }
    sendCommands();
  }

  /// Send the configured split VFO OFF command
  void sendSplitOff() {
    for (String line in splitOff.split(',')) {
      cmdLines.add('$line$freqSuffix');
    }
    sendCommands();
  }

  /// Send the configured command to toggle the VFO split state (if possible)
  void sendSplitToggle() {
    for (String line in splitToggle.split(',')) {
      cmdLines.add('$line$freqSuffix');
    }
    sendCommands();
  }

  /// Send the command from the [modeList] Map to change the mode.
  void sendSetMode(final String modeName) {
    // gather the mode command by name from the [modeList] Map
    var modecmd = modeList[modeName];
    print('mode cmd: $modeName : $modecmd');
    if (modecmd != null && modecmd.isNotEmpty) {
      for (String line in modecmd.split(',')) {
        cmdLines.add('$line$freqSuffix');
      }
      //print('sendSetMode cmds: $cmdLines');
      sendCommands();
    }
  }

  /// Send the derived command to go to a frequency on
  /// a specific VFO
  void sendSetVFOFreq(String freqHz, {int vfo = 0}) {
    String freqcmd = '';
    // ONE special case for CODAN's stupid freq setting command for FreeTx
    if (radioName.startsWith('CODAN')) {
      // I made this exception because I own a couple :) @guitarpicva
      freqcmd = '$freqPrefixA $freqHz $freqHz$freqSuffix';
      print('send codan freq: $freqcmd');
    } else if (freqType == "CAT") {
      freqcmd = buildCATFreq(freqHz, length: freqLength, vfo: vfo);
      print('sendSetVFOFreq: cat: $freqcmd');
    } else if (freqType == "CI-V") {
      freqcmd = vfo == 0 ? freqPrefixA : freqPrefixB;
      freqcmd = buildCIVFreq(freqHz, freqLength, vfo: vfo);
      // freqcmd = '$freqcmd$freqDigits$freqSuffix';
    } else if (freqType == "BCD") {
      // freqcmd = vfo == 0 ? freqPrefixA : freqPrefixB;
      freqcmd = buildBCDFreq(freqHz, length: freqLength, suffix: '01');
      //freqcmd = '$freqcmd$freqDigits$freqSuffix';
    }

    if (freqcmd.isNotEmpty) {
      // covers a rogue freqType value
      for (String line in freqcmd.split(',')) {
        cmdLines.add(line);
      }
    }
    sendCommands();
  }

  /// Send the command to move to VFO A
  void sendToVFOA() {
    for (String line in toVFOA.split(',')) {
      cmdLines.add('$line$freqSuffix');
    }
    bCurrVfoA = true;
    sendCommands();
  }

  /// Send the command to move to VFO B
  void sendToVFOB() {
    for (String line in toVFOB.split(',')) {
      cmdLines.add('$line$freqSuffix');
    }
    bCurrVfoA = false;
    sendCommands();
  }

  /// Send the configured autotune command
  void sendAutoTune() {
    for (String line in autoTune.split(',')) {
      cmdLines.add('$line$freqSuffix');
    }
    sendCommands();
  }

  /// Start the serial or TCP connection to the radio device.
  Future<void> startControlConnection() async {
    if (isTcp) {
      print('get tcp radio...');
      await getTcpRadio(radioAddress, radioTcpPortNumber);
    } else {
      print('get serial radio...');
      await getSerialRadio(radioAddress, serialBaudRate);
    }
  }

  /// Connect to a serial port connected radio and map the data stream.
  Future<void> getSerialRadio(String address, int speed) async {
    try {
      bool open = false;
      var spc = SerialPortConfig();
      // seems to work fine at this speed, but slower also works
      spc.baudRate = speed;
      spc.bits = 8;
      spc.parity = 0;
      spc.stopBits = 1;
      // spc.setFlowControl(SerialPortFlowControl.dtrDsr);
      // spc.setFlowControl(SerialPortFlowControl.rtsCts);
      // spc.setFlowControl(SerialPortFlowControl.xonXoff);
      // spc.setFlowControl(SerialPortFlowControl.none);
      switch (serialFlowControl) {
        case 'No Flow Control':
          spc.setFlowControl(SerialPortFlowControl.none);
          break;
        case 'RTS':
          spc.setFlowControl(SerialPortFlowControl.rtsCts);
          break;
        case 'DTR':
          spc.setFlowControl(SerialPortFlowControl.dtrDsr);
          break;
        case 'Software':
          spc.setFlowControl(SerialPortFlowControl.xonXoff);
          break;
        default:
          spc.setFlowControl(SerialPortFlowControl.none);
          break;
      }
      if (Platform.isLinux || Platform.isMacOS) {
        // print('Linux Port: $address');
        if (address.startsWith("/dev/")) {
          address = address.substring(5);
        }
        serial = SerialPort('/dev/$address'); // i.e. ttyACM0
        open = serial.openReadWrite();
        serial.config = spc;
        print('Port: $address speed: $speed');
      } else {
        // essentially Windows is the only other viable candidate ATM
        print('Port: $address speed: $speed');
        serial = SerialPort(address); // i.e. COM23
        open = serial.openReadWrite();
        spc.dtr = 1; // Windows is weird
        serial.config = spc;
      }
      if (open) {
        print("$address: OPEN!");
        sendSetupLines();
        final reader = SerialPortReader(serial);
        reader.stream.listen(
          (data) async {
            onRadioDataIn(data);
          },
          onError: (error) {
            print('Serial Port Error: ${error.toString()}');
            // Close the reader and serial port and re-open later to recover
            reader.close();
            serial.close();
            Timer(const Duration(seconds: 2), () async {
              await getSerialRadio(address, speed);
            });
          },
          onDone: () {
            print('Serial Port Done');
            reader.close();
            serial.close();
          },
          cancelOnError: false,
        );
      } else {
        print("$address: NOT OPEN!");
        serial.dispose();
      }
      // since the port is open the serial port config is no longer needed
      spc.dispose();
    } catch (se) {
      // connection to radio failed, so
      // tell the UI to open the configuration Drawer
      print('$address - SerialException: ${se.toString()}');
      print("$address: NOT OPENED!");
    }
    return;
  }

  /// Connect to a TCP enabled radio device given the [address] and [port]
  Future<void> getTcpRadio(String address, int port) async {
    var s = await Socket.connect(address, port);
    socket = s;
    socket.listen(
      (data) async {
        onRadioDataIn(data);
      },
      cancelOnError: false,
      onError: (error) {
        print('Radio TCP client error: $error');
      },
      onDone: () {
        print('Radio TCP client finished...');
        client.close();
      },
    );
    sendSetupLines();
  }

  /// Handle onSocketStateChanged in builder for TCP client socket.
  void onSocketConnected() {
    if (bCmdDebug) {
      print('onSocketConnected...');
      writeToClient('onSocketConnected'.codeUnits);
    }
  }

  // When remote control data is complete over the radio connection, handle it.
  void onRadioDataIn(Uint8List data) {
    if (freqType == "CAT") {
      indata += String.fromCharCodes(data.toList());
    } else {
      indata += hex.encode(data).toUpperCase();
    }
    //print('onRadioDataIn: indata= $indata');
    writeToClient(indata.codeUnits);
    if (!indata.contains(freqSuffix)) {
      return;
    } // to get more
    List<String> inds = indata.split(freqSuffix);
    indata = indata.substring(
      indata.lastIndexOf(freqSuffix) + freqSuffix.length,
    );
    for (String ind in inds) {
      // print('onRadioDataIn: ind: $ind');
      // Check the CI-V commands for ack/nack to discard them/
      // Do this first because each test to CI-V later is inside an "else if"
      if (freqType == "CI-V") {
        if (ind.endsWith('FB')) {
          // do this first
          continue; // ACK
        } else if (ind.endsWith('FA')) {
          if (bCmdDebug) {
            if (bClientConnected) {
              writeToClient('NACK: $ind$crlf'.codeUnits);
            }
          }
          continue; // NACK
        }
      }
      if (bStartTcpServer || bStartWebsocketServer) {
        if (bCmdDebug) {
          if (bClientConnected) {
            writeToClient('$ind$crlf'.codeUnits);
          }
        }
        //print('ind: $ind - bCurrVfoA: $bCurrVfoA - vfoAFreqResponse: $vfoAFreqResponse - vfoBFreqResponse: $vfoBFreqResponse');
        if (vfoAResponse.isNotEmpty && ind.startsWith(vfoAResponse)) {
          writeToClient('vfoa$crlf'.codeUnits);
        } else if (vfoBResponse.isNotEmpty && ind.startsWith(vfoBResponse)) {
          // print('dataIn: got vfob');
          writeToClient('vfob$crlf'.codeUnits);
        } else if (modeResponsePrefix.isNotEmpty &&
            ind.startsWith(modeResponsePrefix)) {
          // by looking up against the modeList values
          // print('dataIn: got mode $ind');
          if (freqType == "CAT") {
            for (String mode in modeList.keys) {
              // print('dataIn: CAT modeList mode: $mode');
              if (modeList[mode] == ind) {
                // print('found CAT mode: $mode');
                writeToClient('mode $mode$crlf'.codeUnits);
                break;
              }
            }
          } else if (freqType == "CI-V") {
            List<String> prefixes = modeResponsePrefix.split(',');
            for (String pre in prefixes) {
              if (ind.startsWith(pre)) {
                // print('dataIn: CI-V cmd match: $ind');
                // print('modeList: $modeList');
                for (String civmode in modeList.values) {
                  if (civmode.isEmpty) {
                    continue;
                  }
                  final String mode = civmode.substring(
                    modeResponsePrefix.length,
                  );
                  // print('dataIn: civ mode: $mode cmd: $ind - ${ind.endsWith(mode)}');
                  if (ind.endsWith(mode)) {
                    for (String match in modeList.keys) {
                      // print('match: $match');
                      var modematch = modeList[match];
                      if (modematch != null && modematch.endsWith(mode)) {
                        writeToClient('mode $match$crlf'.codeUnits);
                        break;
                      }
                    }
                  }
                }
              }
            }
          }
        } else if (ind.startsWith(vfoAFreqResponse)) {
          // print('dataIn: vfoa freq response: $ind');
          if (freqType == "CAT") {
            writeToClient(
              'vfoa ${ind.substring(freqPrefixA.length)}$crlf'.codeUnits,
            );
          } else if (freqType == "CI-V") {
            // const int lenny = freqPrefixA.length();
            if (bCurrVfoA) {
              writeToClient('vfoa ${getCIVFreq(ind)}$crlf'.codeUnits);
            } else {
              writeToClient('vfob ${getCIVFreq(ind)}$crlf'.codeUnits);
            }
          } else if (freqType == "BCD") {
            writeToClient('vfob ${getBCDFreq(ind)}$crlf'.codeUnits);
          }
        } else if (ind.startsWith(vfoBFreqResponse)) {
          // print('dataIn: vfoa freq response: $ind');
          if (freqType == "CAT") {
            writeToClient(
              'vfob ${ind.substring(freqPrefixB.length)}$crlf'.codeUnits,
            );
          } else if (freqType == "CI-V") {
            if (bCurrVfoA) {
              writeToClient('vfoa ${getCIVFreq(ind)}$crlf'.codeUnits);
            } else {
              writeToClient('vfob ${getCIVFreq(ind)}$crlf'.codeUnits);
            }
          } else if (freqType == "BCD") {
            writeToClient('vfob ${getBCDFreq(ind)}$crlf'.codeUnits);
          }
        }
      }
    }
  }

  /// Send a single radio command to the radio device either via serial port
  /// or TCP socket.  The [cmd] must be fully formed.
  void sendRadioCommand(Uint8List cmd) {
    if (cmd.length < 2) {
      return;
    }
    if (isTcp) {
      //print('send TCP command: ${String.fromCharCodes(cmd)}');
      // use add(), because write() converts to a String for some stupid reason.
      try {
        socket.add(cmd.toList());
      } catch (e) {
        getTcpRadio(radioAddress, radioTcpPortNumber);
        Timer(Duration(seconds: 1), () {
          socket.add(cmd.toList());
        });
      }
    } else {
      // serial
      //print('send serial command ${hex.encode(cmd)} -- ${String.fromCharCodes(cmd)}');
      try {
        serial.write(cmd);
        serial.drain();
      } catch (e) {
        // try to reconnect and then send the same command 1 second later
        getSerialRadio(radioAddress, serialBaudRate);
        Timer(Duration(seconds: 1), () {
          serial.write(cmd);
        });
      }
    }
  }

  // Frequency command builder utiility functions for CI-V
  String getCIVFreq(final String freqHz) {
    // print('getCIVFreq: $freqHz');
    final int idx = vfoAFreqResponse.length;
    // FEFEE0A403 0005131000 FD == 10130500 Hz
    final String outCIV = freqHz.substring(idx);
    // print('outCIV: $outCIV -- freqLength: $freqLength');
    String out;
    switch (freqLength) {
      case 8:
        out =
            outCIV.substring(6, 8) +
            outCIV.substring(4, 6) +
            outCIV.substring(2, 4) +
            outCIV.substring(0, 2);
        break;
      case 10:
        out =
            outCIV.substring(8, 10) +
            outCIV.substring(6, 8) +
            outCIV.substring(4, 6) +
            outCIV.substring(2, 4) +
            outCIV.substring(0, 2);
        // print('out: $out');
        break;
      case 12:
        out =
            outCIV.substring(10, 12) +
            outCIV.substring(8, 10) +
            outCIV.substring(6, 8) +
            outCIV.substring(4, 6) +
            outCIV.substring(2, 4) +
            outCIV.substring(0, 2);
        break;
      default:
        out = "???";
        break;
    }
    while (out[0] == '0') {
      out = out.substring(1);
    }
    return out;
  }

  /// Build a frequency change command for CI-V
  String buildCIVFreq(final String freq, final int length, {int vfo = 0}) {
    String out;
    String outfreq = freq;
    while (outfreq.length < length) {
      outfreq = '0$outfreq';
    }
    print('buildCIVFreq outfreq:$outfreq');
    // 17 44 35 00 =  17443500 Hz --> 00 35 44 17 00
    switch (length) {
      case 10:
        out =
            outfreq.substring(8, 10) +
            outfreq.substring(6, 8) +
            outfreq.substring(4, 6) +
            outfreq.substring(2, 4) +
            outfreq.substring(0, 2);
        break;
      case 12:
        out =
            outfreq.substring(10, 12) +
            outfreq.substring(8, 10) +
            outfreq.substring(6, 8) +
            outfreq.substring(4, 6) +
            outfreq.substring(2, 4) +
            outfreq.substring(0, 2);
        break;
      default:
        out =
            outfreq.substring(6, 8) +
            outfreq.substring(4, 6) +
            outfreq.substring(2, 4) +
            outfreq.substring(0, 2);
        break;
    }
    // print(<<"buildCIVFreq:"<<out;
    // probably don't need to choose between VFOs because ICOM is stupid
    if (vfo == 0) {
      out = '$freqPrefixA$out$freqSuffix';
    } else {
      out = '$freqPrefixB$out$freqSuffix';
    }
    return out;
  }

  // Frequency command builder utiility functions for CAT
  String getCATFreq(final String freqHz) {
    final int idx = freqPrefixA.length;
    final int endex = freqHz.indexOf(freqSuffix);
    return freqHz.substring(idx, endex + 1);
  }

  /// Build a frequency change command for CAT
  String buildCATFreq(final String freq, {final int length = 8, int vfo = 0}) {
    String outfreq = freq;
    // ensure '0' front padding to [length] digits.
    while (outfreq.length < length) {
      outfreq = '0$outfreq';
    }
    // build the final command output based on vfo choice
    if (vfo == 0) {
      outfreq = '$freqPrefixA$outfreq$freqSuffix';
    } else {
      outfreq = '$freqPrefixB$outfreq$freqSuffix';
    }
    print('buildCATFreq: $outfreq');
    return outfreq;
  }

  /// Frequency command builder utiility functions for old Yaesu BCD (FT-857D era)
  String getBCDFreq(final String freqHz) {
    return freqHz.substring(0, freqLength);
  }

  /// Build a frequency change command for old Yaesu BCD
  String buildBCDFreq(
    final String freq, {
    final int length = 8,
    final String suffix = "01",
  }) {
    String out = '';
    for (int i = 0; i < length; ++i) {
      // print(<<"buildBCDFreq char:"<<freq.at(i);
      out += freq[i];
    }
    // ensure proper length
    while (out.length < length) {
      out = '0$out;';
    }
    return '$out$suffix';
  }

  // TODO The following are functions intended to be setters for private variables
  // but currently, all instance variables are public.  THIS MAY CHANGE, in which
  // case all/most instance variables will become private.  So there will also
  // be many more setters coming as well.

  /// Serial port name or IP address if TCP
  void setRadioAddress(final String address) {
    //  Address may be a serial port name or a TCP server ipv4 address
    radioAddress = address;
  }

  /// File-path of the RSON (JSON) file to configure the radio.
  void setRadioFile(final String radiofile) {
    radioFile = radiofile;
  }

  /// TCP port number of the radio connection if required.
  void setTcpPort(final int port) {
    radioTcpPortNumber = port;
  }

  /// Whether or not the radio connection is a TCP socket (true) or a serial
  /// port (false).
  void setIsTcp(bool istcp) {
    isTcp = istcp;
  }

  /// Baud rate of the serial connection to the radio if required.
  void setBaudRate(final int baudrate) {
    serialBaudRate = baudrate;
  }
}
