#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11"
# dependencies = ["satcfdi==26.12.1"]
# ///
"""Makes the .xml files of this folder: the messages that satcfdi builds for the SAT's
Descarga Masiva, with the throwaway key of this folder and a fixed clock. No network.

  test/fixtures/sat/reference.py test/fixtures/sat

The SAT accepted these messages from satcfdi 26.12.1 in December 2026, and
test/cfdi/sat_messages_test.rb holds cfdi/sat_messages.rb to them, byte for byte. Run it
again to compare with a newer satcfdi when the SAT changes its service.

efirma.cer and efirma.key are not a real e.firma: openssl made them for these tests, with an
invented RFC. The password of the key is "secreto-de-prueba".
"""
import sys, datetime as real
from pathlib import Path
from satcfdi.models import Signer
import satcfdi.pacs.sat as sat

class Fixed(real.datetime):
    @classmethod
    def now(cls, tz=None):
        return cls(2026, 12, 10, 18, 30, 15, 123456, tzinfo=tz)
sat.datetime = Fixed
here = Path(sys.argv[1])
signer = Signer.load(certificate=(here / 'efirma.cer').read_bytes(), key=(here / 'efirma.key').read_bytes(), password='secreto-de-prueba')
d = real.datetime
out = {
  'autentica': sat._CFDIAutenticacion(signer=signer),
  'recibidos': sat._CFDISolicitaDescargaRecibidos(signer=signer, arguments={
      'FechaFinal': d(2026, 12, 9, 23, 59, 59), 'FechaInicial': d(2026, 12, 1), 'RfcEmisor': None, 'RfcReceptor': signer.rfc,
      'RfcSolicitante': signer.rfc, 'TipoSolicitud': 'CFDI', 'TipoComprobante': None, 'EstadoComprobante': sat.EstadoComprobante.VIGENTE,
      'RfcACuentaTerceros': None, 'Complemento': None}),
  'metadata': sat._CFDISolicitaDescargaRecibidos(signer=signer, arguments={
      'FechaFinal': d(2026, 12, 9, 23, 59, 59), 'FechaInicial': d(2026, 12, 1), 'RfcEmisor': None, 'RfcReceptor': signer.rfc,
      'RfcSolicitante': signer.rfc, 'TipoSolicitud': 'Metadata', 'TipoComprobante': None, 'EstadoComprobante': None,
      'RfcACuentaTerceros': None, 'Complemento': None}),
  'emitidos': sat._CFDISolicitaDescargaEmitidos(signer=signer, arguments={
      'FechaFinal': d(2026, 12, 9, 23, 59, 59), 'FechaInicial': d(2026, 12, 1), 'RfcEmisor': signer.rfc, 'RfcReceptores': None,
      'RfcSolicitante': signer.rfc, 'TipoSolicitud': 'CFDI', 'TipoComprobante': None, 'EstadoComprobante': sat.EstadoComprobante.VIGENTE,
      'RfcACuentaTerceros': None, 'Complemento': None}),
  'verifica': sat._CFDIVerificaSolicitudDescarga(signer=signer, arguments={'RfcSolicitante': signer.rfc, 'IdSolicitud': 'aaaaaaaa-1111-4222-8333-444444444444'}),
  'descarga': sat._CFDIDescargaMasiva(signer=signer, arguments={'RfcSolicitante': signer.rfc, 'IdPaquete': 'AAAAAAAA-1111-4222-8333-444444444444_01'}),
}
for name, value in out.items():
    text = value.get_payload().decode()
    (here / f'{name}.xml').write_text(text)
