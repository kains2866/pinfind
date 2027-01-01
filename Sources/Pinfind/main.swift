import PinfindApp
import PinfindContent
Application.prepareProfile()
#if DEBUG
// The isolated workflow preview must not open the real content databases or models.
if Application.isWorkflowPreview { Application.run() }
else { Application.run(appExtension: PinfindExtension()) }
#else
Application.run(appExtension: PinfindExtension())
#endif
