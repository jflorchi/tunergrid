package io.paratek.tunergrid.data.remote

/** Typed errors mirroring `DispatcharrError` in the Apple app. */
sealed class DispatcharrException(message: String?, cause: Throwable? = null) :
    Exception(message, cause) {

    class InvalidUrl : DispatcharrException("The server address is not valid.")

    class Unauthorized(val detail: String?) :
        DispatcharrException(detail ?: "You are not authorized. Check your credentials.")

    class ServerError(val statusCode: Int) :
        DispatcharrException("The server returned an error ($statusCode).")

    class DecodingFailure(cause: Throwable) :
        DispatcharrException("The server response could not be read.", cause)

    class NetworkFailure(cause: Throwable) :
        DispatcharrException(cause.message ?: "A network error occurred.", cause)
}
